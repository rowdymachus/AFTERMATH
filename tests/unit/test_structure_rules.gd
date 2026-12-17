extends UnitTest
## Port of Roblox StructureRulesTests S1-S6 and E0-E6, in metres (grid 2 m instead of
## 4 studs). W1-W8 and L1-L6 (world-state leases) are deferred with the G3 specs.

const G := StructureConfig.GRID


func _k(cx: float, cz: float, rot: int) -> String:
	return StructureGeometry.edge_key(cx, cz, rot)


## Closed room of cells [x0, x1] x [z0, z1], minus optional gap keys.
func _room(x0: int, x1: int, z0: int, z1: int, gaps: Array = []) -> Dictionary:
	var w := {}
	for k in range(x0, x1 + 1):
		w[StructureGeometry.edge_key_idx(0, k, z0)] = true
		w[StructureGeometry.edge_key_idx(0, k, z1 + 1)] = true
	for k in range(z0, z1 + 1):
		w[StructureGeometry.edge_key_idx(1, x0, k)] = true
		w[StructureGeometry.edge_key_idx(1, x1 + 1, k)] = true
	for g in gaps:
		w.erase(g)
	return w


func _box_xz(cx: float, cz: float, rot: int) -> Rect2:
	var b := StructureGeometry.overlap_box("plank_wall", cx, 0.0, cz, rot, 2.4)
	var c: Vector3 = b["center"]
	var s: Vector3 = b["size"]
	return Rect2(c.x - s.x / 2.0, c.z - s.z / 2.0, s.x, s.z)


func _disjoint(a: Rect2, b: Rect2) -> bool:
	return a.end.x <= b.position.x or b.end.x <= a.position.x or a.end.y <= b.position.y or b.end.y <= a.position.y


func test_s1_snap_centres() -> bool:
	check_eq(StructureGeometry.snap(2.55, 4.95, 0), Vector2(3, 4), "rot0:")
	check_eq(StructureGeometry.snap(2.55, 4.95, 1), Vector2(2, 5), "rot1:")
	check_eq(StructureGeometry.snap(-0.05, -0.05, 0), Vector2(-1, 0), "neg:")
	return true


func test_s2_end_to_end_and_corner_walls_do_not_overlap() -> bool:
	var a := _box_xz(1, 0, 0)
	var b := _box_xz(3, 0, 0)   # end to end
	var c := _box_xz(2, 1, 1)   # corner at (2, 0)
	var d := _box_xz(0, 1, 1)   # corner at (0, 0)
	check(_disjoint(a, b), "end to end overlaps")
	check(_disjoint(a, c) and _disjoint(b, c), "corner overlaps")
	check(_disjoint(a, d), "corner overlaps (west)")
	check(not _disjoint(a, _box_xz(1, 0, 0)), "same spot not detected")
	return true


func test_s3_overlap_box_size_and_height() -> bool:
	var b := StructureGeometry.overlap_box("plank_wall", 1, 5.0, 0, 0, 2.4)
	var s: Vector3 = b["size"]
	check(s.is_equal_approx(Vector3(1.3, 2.3, 0.2)), str(s))
	check(is_equal_approx(b["center"].y, 6.25), str(b["center"]))
	var b1 := StructureGeometry.overlap_box("plank_wall", 0, 0.0, 1, 1, 2.4)
	check(b1["size"].is_equal_approx(Vector3(0.2, 2.3, 1.3)), "rot1 swaps axes: %s" % str(b1["size"]))
	return true


func test_s4_request_fuzz() -> bool:
	var L := StructureConfig.COORD_LIMIT
	var bad := [
		[null, 0, 0, 0], ["nope", 0, 0, 0], ["plank_wall", NAN, 0, 0], ["plank_wall", INF, 0, 0],
		["plank_wall", 0, L + 1, 0], ["plank_wall", 0, 0, 2], ["plank_wall", "1", 0, 0],
		["a".repeat(65), 0, 0, 0], ["plank_wall", 0, 0, 0.5], ["plank_wall", 0, 0, "1"], ["plank_wall", 0, 0, null],
	]
	for i in bad.size():
		var b: Array = bad[i]
		check(StructureGeometry.validate_request(b[0], b[1], b[2], b[3]) != "", "case %d accepted" % i)
	check_eq(StructureGeometry.validate_request("plank_wall", 10, -20.5, 1), "", "valid:")
	check_eq(StructureGeometry.validate_request("plank_wall", 10.0, -20.0, 1.0), "", "JSON floats:")
	return true


func test_s5_ground_fit() -> bool:
	check_eq(StructureGeometry.ground_fit("plank_wall", [0, 0, null, 0, 0], [1, 1, 1, 1, 1])["reason"], "NoGround")
	check_eq(StructureGeometry.ground_fit("plank_wall", [0, 0, 0, 0, 0], [1, 1, 0.8, 1, 1])["reason"], "TooSteep")
	check_eq(StructureGeometry.ground_fit("plank_wall", [0, 0, 0.6, 0, 0], [1, 1, 1, 1, 1])["reason"], "Uneven")
	check_eq(StructureGeometry.ground_fit("plank_wall", [0, 0], [1, 1])["reason"], "NoGround", "wrong count:")
	var r := StructureGeometry.ground_fit("plank_wall", [0.25, 0.1, 0.5, 0.25, 0.25], [1, 0.9, 1, 1, 1])
	check(r["ok"], r["reason"])
	check(is_equal_approx(r["base_y"], 0.1) and is_equal_approx(r["height"], 2.8), "%s %s" % [r.get("base_y"), r.get("height")])
	return true


func test_s6_edge_key_matches_enclosure_grid() -> bool:
	var p := StructureGeometry.snap(2.5, 0.2, 0)
	check_eq(_k(p.x, p.y, 0), "0:1:0")
	var q := StructureGeometry.snap(-0.2, 2.5, 1)
	check_eq(_k(q.x, q.y, 1), "1:0:1")
	var n := StructureGeometry.snap(-2.5, -3.9, 0)
	check_eq(_k(n.x, n.y, 0), "0:-2:-2", "negative:")
	return true


func test_e0_constants() -> bool:
	check(StructureConfig.ENCLOSE_RADIUS_CELLS == 8 and StructureConfig.GRID == 2.0, "window")
	check(StructureConfig.MAP_MIN_CELL == -1024 and StructureConfig.MAP_MAX_CELL == 1023, "map")
	var corner := StructureGeometry.snap(StructureConfig.COORD_LIMIT, StructureConfig.COORD_LIMIT, 0)
	check(corner.x < (StructureConfig.MAP_MAX_CELL + 1) * G, "coord limit keeps the footprint on the map")
	return true


func test_e1_closing_last_gap_with_player_inside_refused() -> bool:
	var gap := StructureGeometry.edge_key_idx(0, 1, 0)
	var w := _room(0, 2, 0, 2, [gap])
	check(EnclosureRules.would_enclose(w, gap, [Vector2(3, 3)]), "not refused")
	check(not EnclosureRules.would_enclose(w, gap, [Vector2(30, 30)]), "refused with nobody inside")
	return true


func test_e2_already_enclosed_player_blocks_nothing() -> bool:
	var w := _room(0, 2, 0, 2)
	check(not EnclosureRules.can_escape(w, 3, 3), "setup")
	check(not EnclosureRules.would_enclose(w, StructureGeometry.edge_key_idx(0, 7, 10), [Vector2(3, 3)]), "unrelated")
	check(not EnclosureRules.would_enclose(w, StructureGeometry.edge_key_idx(1, 1, 1), [Vector2(3, 3)]), "inner")
	return true


func test_e3_window_limit() -> bool:
	check(not EnclosureRules.can_escape(_room(-7, 7, -7, 7), 1, 1), "15x15")
	check(EnclosureRules.can_escape(_room(-8, 8, -8, 8), 1, 1), "17x17 (limit)")
	check(not EnclosureRules.can_escape(_room(0, 7, 0, 7), 1, 1), "8x8 corner")
	check(EnclosureRules.can_escape(_room(0, 8, 0, 8), 1, 1), "9x9 corner (limit)")
	return true


func test_e4_ring_gaps_escape_and_closing_is_refused() -> bool:
	var gaps := {
		"S": StructureGeometry.edge_key_idx(0, 0, -7), "N": StructureGeometry.edge_key_idx(0, 0, 8),
		"W": StructureGeometry.edge_key_idx(1, -7, 0), "E": StructureGeometry.edge_key_idx(1, 8, 0),
	}
	for name in gaps:
		var w := _room(-7, 7, -7, 7, [gaps[name]])
		check(EnclosureRules.can_escape(w, 1, 1), "gap %s" % name)
		check(EnclosureRules.would_enclose(w, gaps[name], [Vector2(1, 1)]), "closing %s" % name)
	return true


func test_e5_map_clipping() -> bool:
	var edge_x := (StructureConfig.MAP_MAX_CELL + 1) * G - 1.0  # inside the last cell
	check(EnclosureRules.can_escape({}, edge_x, 1), "open map edge")
	var w := {}
	for k in range(1021, 1024):
		w[StructureGeometry.edge_key_idx(0, k, 0)] = true
		w[StructureGeometry.edge_key_idx(0, k, 3)] = true
	w[StructureGeometry.edge_key_idx(1, 1021, 0)] = true
	w[StructureGeometry.edge_key_idx(1, 1021, 2)] = true
	check(EnclosureRules.can_escape(w, edge_x, 3), "pocket with gap")
	check(EnclosureRules.would_enclose(w, StructureGeometry.edge_key_idx(1, 1021, 1), [Vector2(edge_x, 3)]), "pocket closed")
	var corner := -(StructureConfig.MAP_MAX_CELL + 1) * G + 1.0
	var w2 := {StructureGeometry.edge_key_idx(1, -1023, -1024): true}
	check(EnclosureRules.would_enclose(w2, StructureGeometry.edge_key_idx(0, -1024, -1023), [Vector2(corner, corner)]), "corner")
	return true


func test_e6_negative_zero_same_cell() -> bool:
	check(not EnclosureRules.can_escape(_room(-1, 0, -1, 0), -0.0, -0.0), "-0 position escaped a closed room")
	return true
