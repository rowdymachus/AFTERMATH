extends "study_base.gd"
## Visual exploration for owner review: one oak, rock, house, stone wall, axe, ground.

const TIMBER := Color(0.335, 0.285, 0.235)
const TIMBER_GREY := Color(0.47, 0.41, 0.34)
const DAUB := Color(0.74, 0.70, 0.62)
const DAUB_NEW := Color(0.73, 0.645, 0.515)
const STONE := Color(0.585, 0.585, 0.565)
const STRAW := Color(0.48, 0.435, 0.345)
const STRAW_NEW := Color(0.60, 0.53, 0.39)
const DARK := Color(0.10, 0.085, 0.07)
const HIDE := Color(0.36, 0.275, 0.20)
const ROUGH_IRON := Color(0.33, 0.32, 0.31)

var hn := FastNoiseLite.new()
var solid: Array = []


func _init() -> void:
	for d in ["meshes", "materials", "textures"]:
		DirAccess.make_dir_recursive_absolute(OUT + d)
	rng.seed = 11
	hn.seed = 9
	hn.frequency = 0.03
	_textures()
	_paint_texture()
	_study_materials()
	_study_oak()
	_study_rock()
	_study_house()
	_study_stone_wall()
	_study_axe()
	_study_ground()
	for k in counts:
		print("[tris] %s = %d" % [k, counts[k]])
	print("[build] done")
	quit()


# ------------------------------------------------------------------ painted textures

func _strokes(count: int, len_: Vector2, wid: Vector2, ang: Vector2, val: Vector2, alpha: float, start := 0.5, over := PackedFloat32Array()) -> PackedFloat32Array:
	var n := 512
	var a := PackedFloat32Array()
	a.resize(n * n)
	a.fill(start)
	if not over.is_empty():
		a = over
	for i in count:
		var c := Vector2(rng.randf() * n, rng.randf() * n)
		var d := Vector2.from_angle(PI / 2.0 + rng.randf_range(ang.x, ang.y))
		var o := d.orthogonal()
		var l := rng.randf_range(len_.x, len_.y) / 2.0
		var w := rng.randf_range(wid.x, wid.y) / 2.0
		var v := rng.randf_range(val.x, val.y)
		var ex := int(absf(d.x) * l + absf(o.x) * w) + 1
		var ey := int(absf(d.y) * l + absf(o.y) * w) + 1
		var wob := rng.randf_range(-0.25, 0.25)
		for y in range(-ey, ey + 1):
			for x in range(-ex, ex + 1):
				var u := (x * d.x + y * d.y) / l
				var s := (x * o.x + y * o.y) / w + wob * u * u
				# firm brush edge, dry tail
				var m := 1.0 - maxf(absf(s), absf(u) * absf(u))
				if m <= 0.0:
					continue
				var k := posmod(int(c.y) + y, n) * n + posmod(int(c.x) + x, n)
				a[k] = lerpf(a[k], v, alpha * minf(1.0, m * 3.5))
	return a


func _paint_texture() -> void:
	var wood := _strokes(520, Vector2(90, 260), Vector2(5, 18), Vector2(-0.03, 0.03), Vector2(0.22, 0.85), 0.55)
	var dabs := _strokes(620, Vector2(40, 100), Vector2(18, 46), Vector2(-1.5, 1.5), Vector2(0.28, 0.80), 0.42)
	var straw := _strokes(2600, Vector2(40, 110), Vector2(3, 7), Vector2(-0.12, 0.12), Vector2(0.12, 0.95), 0.6)
	var bark := _strokes(520, Vector2(50, 130), Vector2(10, 26), Vector2(-0.22, 0.22), Vector2(0.35, 0.9), 0.65)
	wood = _strokes(1300, Vector2(60, 220), Vector2(2.2, 4.5), Vector2(-0.03, 0.03), Vector2(0.05, 0.95), 0.42, 0.5, wood)
	dabs = _strokes(5200, Vector2(5, 20), Vector2(4, 11), Vector2(-1.5, 1.5), Vector2(0.08, 0.95), 0.30, 0.5, dabs)
	straw = _strokes(3000, Vector2(40, 120), Vector2(2.2, 3.4), Vector2(-0.16, 0.16), Vector2(0.0, 1.0), 0.6, 0.5, straw)
	bark = _strokes(1500, Vector2(20, 70), Vector2(2.5, 7), Vector2(-0.3, 0.3), Vector2(0.15, 1.0), 0.4, 0.5, bark)
	# dark cracks painted last
	var cracks := _strokes(210, Vector2(50, 170), Vector2(4, 9), Vector2(-0.18, 0.18), Vector2(1, 1), 0.9, 0.0)
	var bytes := PackedByteArray()
	bytes.resize(512 * 512 * 4)
	for i in 512 * 512:
		bytes[i * 4] = int(wood[i] * 255)
		bytes[i * 4 + 1] = int(dabs[i] * 255)
		bytes[i * 4 + 2] = int(straw[i] * 255)
		bytes[i * 4 + 3] = int(lerpf(bark[i], 0.06, cracks[i]) * 255)
	_tex("paint", Image.create_from_data(512, 512, false, Image.FORMAT_RGBA8, bytes))


func _study_materials() -> void:
	_shader("painted", {"paint_tex": tex["paint"], "noise_tex": tex["noise"]})
	_shader("plant", {})
	_shader("foliage", {"leaf_tex": tex["leaves"], "wind": 0.04})
	var pal := {"noise_tex": tex["noise"], "grass_dark": Color(0.225, 0.275, 0.15), "grass_light": Color(0.43, 0.455, 0.265),
		"earth": Color(0.43, 0.365, 0.285), "worn": PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO])}
	_shader("grass", pal)
	pal["paint_tex"] = tex["paint"]
	_shader("ground", pal)
	_shader("sky", {"noise_tex": tex["noise"], "top_color": Color(0.27, 0.45, 0.65), "horizon_color": Color(0.74, 0.81, 0.85),
		"below_color": Color(0.42, 0.40, 0.30), "cloud_color": Color(0.97, 0.96, 0.93), "cloud_cover": 0.45})


# ------------------------------------------------------------------ sculpted shapes

func _tone(c: Color, k: float) -> Color:
	return Color(c.r * k, c.g * k, c.b * k)


## Irregular block with soft-looking cut edges, painted lighter along the edges. 44 triangles.
func _block(st: SurfaceTool, t: Transform3D, size: Vector3, c: Color, jitter := 0.08, bevel := 0.2, low := 0.72, edge := 1.2, soft := 0.0) -> void:
	var h := size / 2.0
	var bv := minf(h.x, minf(h.y, h.z)) * bevel * 2.0
	var corner := {}
	for i in 8:
		var s := Vector3(1 if i & 1 else -1, 1 if i & 2 else -1, 1 if i & 4 else -1)
		corner[i] = [s, Vector3(s.x * h.x * (1 - rng.randf() * jitter * 2), s.y * h.y * (1 - rng.randf() * jitter * 2), s.z * h.z * (1 - rng.randf() * jitter * 2))]
	var off := Vector2(rng.randf(), rng.randf())
	var pt := func(i: int, ax: int) -> Vector3:
		var p: Vector3 = corner[i][1]
		for b in 3:
			if b != ax:
				p[b] -= corner[i][0][b] * bv
		return p
	var uvf := func(p: Vector3, ax: int) -> Vector2:
		return (Vector2(p.z, p.y) if ax == 0 else (Vector2(p.x, p.z) if ax == 1 else Vector2(p.x, p.y))) * 0.55 + off
	var nn := func(i: int, ax: int) -> Vector3:
		var v := Vector3.ZERO
		v[ax] = corner[i][0][ax]
		return t.basis * v.lerp(corner[i][0] * 0.577, soft)
	var col := func(p: Vector3, k: float) -> Color:
		return _tone(c, lerpf(low, 1.0, clampf(p.y / size.y + 0.5, 0, 1)) * k)
	for ax in 3:
		var b := (ax + 1) % 3
		var d := (ax + 2) % 3
		for s in 2:
			var ids := [s << ax, (s << ax) | (1 << b), (s << ax) | (1 << b) | (1 << d), (s << ax) | (1 << d)]
			var ps: Array = ids.map(func(i): return pt.call(i, ax))
			_quad(st, ps.map(func(p): return t * p), ps.map(func(p): return uvf.call(p, ax)), ps.map(func(p): return col.call(p, 1.0)), nn.call(ids[0], ax))
		# the four edges running along ax
		for e in 4:
			var i0 := ((e & 1) << b) | ((e >> 1) << d)
			var i1 := i0 | (1 << ax)
			var ps := [pt.call(i0, b), pt.call(i1, b), pt.call(i1, d), pt.call(i0, d)]
			var ns := [nn.call(i0, b), nn.call(i1, b), nn.call(i1, d), nn.call(i0, d)]
			_quad(st, ps.map(func(p): return t * p), ps.map(func(p): return uvf.call(p, b)), ps.map(func(p): return col.call(p, edge)), ns[0] + ns[2], ns)
	for i in 8:
		var ps := [pt.call(i, 0), pt.call(i, 1), pt.call(i, 2)]
		var ns := [nn.call(i, 0), nn.call(i, 1), nn.call(i, 2)]
		_tri(st, ps.map(func(p): return t * p), ps.map(func(p): return uvf.call(p, 0)), ps.map(func(p): return col.call(p, edge)), ns[0] + ns[1] + ns[2], ns)


## Hand-hewn beam from a to b: bows a little, changes width, painted edges.
func _hewn(st: SurfaceTool, a: Vector3, b: Vector3, w: float, d: float, c: Color, wide := Vector3.RIGHT, segs := 3, rough := 0.10, taper := 1.0, bow := 0.012) -> void:
	kind = 0.0
	var y := (b - a).normalized()
	var x := wide.slide(y).normalized()
	var z := x.cross(y)
	var length := a.distance_to(b)
	var bend := (x * rng.randf_range(-1, 1) + z * rng.randf_range(-0.5, 0.5)) * bow * length
	var off := Vector2(rng.randf(), rng.randf())
	var rings: Array = []
	for i in segs + 1:
		var k := float(i) / segs
		var mid := a.lerp(b, k) + bend * sin(k * PI)
		var ww := w * lerpf(1.0, taper, k)
		var dd := d * lerpf(1.0, taper, k)
		var ring: Array = []
		var bv := minf(ww, dd) * 0.17
		for s in [Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)]:
			var hw := ww / 2 * (1 + rng.randf_range(-rough, rough))
			var hd := dd / 2 * (1 + rng.randf_range(-rough, rough))
			# order goes round: point on the X face, point on the Z face
			var px := [mid + x * s.x * hw + z * s.y * (hd - bv), x * s.x]
			var pz := [mid + x * s.x * (hw - bv) + z * s.y * hd, z * s.y]
			ring.append_array([px, pz] if s.x * s.y > 0 else [pz, px])
		rings.append(ring)
	for i in segs:
		var v0 := length * i / segs * 0.55
		var v1 := length * (i + 1) / segs * 0.55
		for s in 8:
			var s2 := (s + 1) % 8
			var q := [rings[i][s], rings[i][s2], rings[i + 1][s2], rings[i + 1][s]]
			var is_edge: bool = s % 2 == 0
			var cc := _tone(c, 1.32 if is_edge else 1.0)
			var u0 := s * 0.13
			_quad(st, q.map(func(p): return p[0]), [Vector2(u0, v0) + off, Vector2(u0 + 0.12, v0) + off, Vector2(u0 + 0.12, v1) + off, Vector2(u0, v1) + off],
				[cc, cc, cc, cc], q[0][1] + q[1][1], q.map(func(p): return p[1]))
	for e in [[0, -y], [segs, y]]:
		var r: Array = rings[e[0]]
		for s in range(1, 7):
			_tri(st, [r[0][0], r[s][0], r[s + 1][0]], [off, off + Vector2(0.1, 0), off + Vector2(0.1, 0.02)], [_tone(c, 1.35), _tone(c, 1.35), _tone(c, 1.35)], e[1])


# ------------------------------------------------------------------ oak

func _limb(st: SurfaceTool, pts: Array, r0: float, r1: float, sides: int, c := BARK) -> void:
	# smooth curve through the given points
	var curve := Curve3D.new()
	for i in pts.size():
		var tan_: Vector3 = (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]) * 0.17
		curve.add_point(pts[i], -tan_, tan_)
	var n := (pts.size() - 1) * 2
	var ps: Array = []
	var rs: Array = []
	for i in n + 1:
		var k := float(i) / n
		ps.append(curve.sample_baked(curve.get_baked_length() * k))
		rs.append(lerpf(r0, r1, pow(k, 0.8)) * rng.randf_range(0.93, 1.09))
	_tube(st, ps, rs, sides, c, null, _tone(c, 0.6), 0.0, 0.85)


func _study_oak() -> void:
	var bark := Color(0.44, 0.385, 0.315)
	var t := _st()
	kind = 3.0
	moss = 0.75
	_tube(t, [Vector3(0, -0.3, 0), Vector3(0.0, 0.12, 0), Vector3(0.05, 0.55, 0.02), Vector3(0.16, 1.2, 0.0), Vector3(0.2, 1.9, -0.05), Vector3(0.08, 2.6, -0.06)],
		[0.80, 0.66, 0.53, 0.46, 0.45, 0.43], 14, bark, null, null, 0.5, 0.7)
	for i in 6:   # roots
		var a := TAU * i / 6.0 + rng.randf_range(-0.3, 0.3)
		var d := Vector3(cos(a), 0, sin(a))
		_limb(t, [d * 0.3 + Vector3(0, 0.5, 0), d * 0.75 + Vector3(0, 0.14, 0), d * rng.randf_range(1.15, 1.6) + Vector3(0, -0.12, 0)], 0.24, 0.07, 6, _tone(bark, 0.85))
	moss = 0.25
	var clumps := [
		[Vector3(-2.7, 4.35, 0.4), 1.05, 0.62], [Vector3(-3.75, 4.0, 0.1), 0.72, 0.6], [Vector3(-2.3, 5.25, -0.6), 1.0, 0.66],
		[Vector3(-1.3, 6.05, -0.5), 1.1, 0.68], [Vector3(-0.1, 6.95, 0.1), 1.05, 0.70], [Vector3(1.05, 6.6, -0.3), 0.95, 0.66],
		[Vector3(2.0, 5.75, 0.6), 1.05, 0.66], [Vector3(3.3, 4.75, -0.2), 1.0, 0.60], [Vector3(4.35, 4.15, 0.2), 0.68, 0.58],
		[Vector3(0.7, 5.1, 1.9), 1.05, 0.62], [Vector3(1.75, 4.6, 2.3), 0.62, 0.6], [Vector3(0.4, 5.3, -2.0), 1.15, 0.64], [Vector3(-1.4, 4.75, 2.0), 0.85, 0.6],
		[Vector3(-0.2, 5.75, 0.8), 0.9, 0.6],
	]
	var fork := Vector3(0.08, 2.5, -0.06)
	_limb(t, [fork, Vector3(-0.8, 3.2, 0.1), Vector3(-1.7, 3.5, 0.3), Vector3(-2.7, 4.1, 0.4)], 0.31, 0.10, 8, bark)
	_limb(t, [fork, Vector3(-0.35, 3.7, -0.4), Vector3(-1.1, 4.6, -0.5), Vector3(-1.5, 5.5, -0.7)], 0.26, 0.09, 7, bark)
	_limb(t, [fork, Vector3(0.35, 3.7, 0.0), Vector3(0.25, 5.0, 0.1), Vector3(0.4, 6.4, 0.0)], 0.32, 0.09, 8, bark)
	_limb(t, [fork, Vector3(0.9, 3.3, 0.2), Vector3(1.9, 3.8, 0.1), Vector3(3.4, 4.3, -0.1)], 0.29, 0.09, 8, bark)
	_limb(t, [Vector3(1.2, 3.45, 0.2), Vector3(1.7, 4.4, 0.4), Vector3(2.0, 5.5, 0.5)], 0.16, 0.07, 6, bark)
	_limb(t, [Vector3(0.3, 3.4, 0.1), Vector3(0.5, 4.0, 1.0), Vector3(0.6, 4.8, 1.8)], 0.17, 0.07, 6, bark)
	_limb(t, [Vector3(0.2, 3.3, -0.1), Vector3(0.4, 4.1, -1.1), Vector3(0.5, 5.0, -2.0)], 0.17, 0.07, 6, bark)
	_limb(t, [Vector3(-1.0, 3.25, 0.15), Vector3(-1.2, 3.8, 1.2), Vector3(-1.3, 4.5, 2.0)], 0.13, 0.06, 6, bark)
	_limb(t, [Vector3(-2.3, 3.85, 0.35), Vector3(-3.0, 3.85, 0.2), Vector3(-3.8, 3.95, 0.1)], 0.09, 0.035, 5, bark)
	_limb(t, [Vector3(2.8, 4.1, 0.0), Vector3(3.6, 4.05, 0.15), Vector3(4.4, 4.1, 0.2)], 0.09, 0.035, 5, bark)
	_limb(t, [Vector3(1.75, 4.7, 0.4), Vector3(1.6, 5.7, 0.0), Vector3(1.1, 6.5, -0.3)], 0.10, 0.04, 5, bark)
	# a broken, dead branch
	_limb(t, [Vector3(0.0, 1.8, 0.0), Vector3(0.62, 2.2, 0.62), Vector3(1.05, 2.65, 1.0)], 0.13, 0.075, 6, Color(0.55, 0.51, 0.45))
	moss = 0.0
	var f := _st()
	_foliage(f, clumps, 5.2, 0.86)
	_scene("oak", Node3D.new(), [_mi("Mesh", _mesh("oak", [[t, "painted"], [f, "foliage"]]))])
	var ft := _st()
	kind = 3.0
	_tube(ft, [Vector3(0, -0.5, 0), Vector3(0, 3.4, 0)], [0.45, 0.25], 5, bark * 0.8)
	var ff := _st()
	_foliage(ff, [[Vector3(0, 5.0, 0), 2.1, 0.75], [Vector3(1.7, 4.0, 0.5), 1.6, 0.7], [Vector3(-1.7, 4.1, -0.3), 1.7, 0.7]], 0.0, 0.0, 1, 0.0)
	_mesh("oak_far", [[ft, "painted"], [ff, "foliage"]])


# ------------------------------------------------------------------ rock and stone wall

func _study_rock() -> void:
	kind = 1.0
	moss = 0.8
	rng.seed = 31
	var size := Vector3(1.15, 0.85, 0.85)
	var cuts: Array = []
	for i in 14:
		var a := TAU * i / 14.0 + rng.randf_range(-0.3, 0.3)
		cuts.append([Vector3(cos(a), rng.randf_range(-0.05, 0.5), sin(a)).normalized(), rng.randf_range(0.62, 0.86)])
	cuts.append([Vector3(0.22, 1, 0.1).normalized(), 0.66])
	cuts.append([Vector3(-0.5, 0.9, 0.25).normalized(), 0.72])
	var ico := _ico(3)
	var pts: Array = ico[0].map(func(p: Vector3):
		var q := p
		for c in cuts:
			var over: float = q.dot(c[0]) - c[1]
			if over > 0.0:
				q -= c[0] * over
		# limestone lies in beds: softly stepped layers
		var layer := q.y + q.x * 0.16 + q.z * 0.05
		var pinch := 1.0 - 0.13 * smoothstep(0.08, 0.20, layer) - 0.12 * smoothstep(0.40, 0.50, layer)
		return Vector3(q.x * pinch, maxf(q.y, -0.4), q.z * pinch) * size + Vector3(0, 0.12, 0))
	var ns: Array = []
	ns.resize(pts.size())
	ns.fill(Vector3.ZERO)
	for f in ico[1]:
		var n: Vector3 = (pts[f[1]] - pts[f[0]]).cross(pts[f[2]] - pts[f[0]])
		if n.dot(ico[0][f[0]]) < 0:
			n = -n
		for i in f:
			ns[i] += n
	var st := _st()
	for f in ico[1]:
		var v: Array = f.map(func(i): return pts[i])
		if v[0].y < -0.16 and v[1].y < -0.16 and v[2].y < -0.16:
			continue
		var fn: Vector3 = (v[1] - v[0]).cross(v[2] - v[0]).normalized()
		if fn.dot(ns[f[0]]) < 0.0:
			fn = -fn
		var n: Array = f.map(func(i): return (ns[i].normalized() + fn * 0.9).normalized())
		var out: Vector3 = n[0] + n[1] + n[2]
		var ax := out.abs().max_axis_index()
		var cols: Array = f.map(func(i):
			var p: Vector3 = pts[i]
			return _tone(STONE, lerpf(0.68, 1.06, clampf(p.y / 0.75, 0, 1))))
		_tri(st, v, v.map(func(q): return (Vector2(q.z, q.y) if ax == 0 else (Vector2(q.x, q.z) if ax == 1 else Vector2(q.x, q.y))) * 0.6), cols, out, n)
	for i in 7:   # pieces frost has broken off
		var ra := rng.randf_range(-0.6, 2.6)
		var rs := rng.randf_range(0.10, 0.30)
		_stone(st, Vector3(cos(ra) * rng.randf_range(1.05, 1.5), rs * 0.15, sin(ra) * rng.randf_range(0.85, 1.25)), Vector3(rs * 1.4, rs * 0.7, rs), rng.randf() * TAU, 0.25)
	moss = 0.0
	rng.seed = 12
	_scene("rock", Node3D.new(), [_mi("Mesh", _mesh("rock", [[st, "painted"]]))])


func _stone(st: SurfaceTool, at: Vector3, size: Vector3, yaw := 0.0, tilt := 0.05) -> void:
	var b := Basis(Vector3.UP, yaw) * Basis.from_euler(Vector3(rng.randf_range(-tilt, tilt), rng.randf_range(-tilt, tilt), rng.randf_range(-tilt, tilt)))
	var c := _vary(STONE, 0.13).lerp(Color(0.60, 0.53, 0.42), rng.randf() * 0.35)
	_block(st, Transform3D(b, at), size * Vector3(1.13, 1.10, 1.05), c, rng.randf_range(0.10, 0.19), rng.randf_range(0.12, 0.25), 0.60, 1.10, 0.28)


func _study_stone_wall() -> void:
	# dry-stone field wall, 4 m, its right end long since fallen
	var st := _st()
	kind = 1.0
	moss = 0.8
	for course in 4:   # packed rubble inside
		_block(st, Transform3D(Basis.IDENTITY, Vector3(1.85 - course * 0.32, 0.10 + course * 0.25, 0)), Vector3(3.5 - course * 0.62, 0.27, 0.40 - course * 0.03), _tone(STONE, 0.36), 0.0, 0.02, 1.0, 1.0)
	var y := -0.08
	for course in 4:
		var h: float = [0.32, 0.26, 0.24, 0.20][course]
		var end := 4.0 - course * course * 0.13 - course * 0.22
		var x := -0.06 * course
		x = maxf(0, x)
		while x < end:
			var w := rng.randf_range(0.30, 0.62)
			var depth := 0.56 - course * 0.045
			for side in [-1.0, 1.0]:
				_stone(st, Vector3(x + w / 2, y + h / 2, side * depth * 0.25), Vector3(w * 1.02, h * rng.randf_range(0.98, 1.16), depth * rng.randf_range(0.48, 0.60)), 0.0, 0.07)
				if rng.randf() < 0.55:   # small wedge stones pushed into the gaps
					_stone(st, Vector3(x + rng.randf_range(-0.03, 0.03), y + h * rng.randf_range(0.75, 1.0), side * depth * 0.44), Vector3(rng.randf_range(0.08, 0.16), rng.randf_range(0.05, 0.09), 0.10), 0.0, 0.3)
			x += w
		y += h * 0.97
	var x2 := 0.0
	while x2 < 2.5:   # cope stones standing on edge
		var w2 := rng.randf_range(0.13, 0.22)
		_stone(st, Vector3(x2 + w2 / 2, y + 0.12, 0), Vector3(w2, rng.randf_range(0.25, 0.33), rng.randf_range(0.40, 0.47)), 0.0, 0.13)
		x2 += w2 * 0.98
	for i in 9:   # tumble
		var s := rng.randf_range(0.2, 0.42)
		_stone(st, Vector3(rng.randf_range(3.7, 5.0), s * 0.18, rng.randf_range(-0.6, 0.75)), Vector3(s * 1.3, s * 0.75, s), rng.randf() * TAU, 0.3)
	moss = 0.0
	_scene("stone_wall", Node3D.new(), [_mi("Mesh", _mesh("stone_wall", [[st, "painted"]]))])


# ------------------------------------------------------------------ house

const HX := 3.0
const HZ := 2.1
const SILL := 0.52
const PLATE := 2.68
const RIDGE := 5.36
const PITCH := 0.8727   # 50 degrees


## Hand-smoothed clay panel, slightly swollen, darker in its corners.
func _daub(st: SurfaceTool, o: Vector3, u: Vector3, out: Vector3, w: float, h: float, c: Color, damp := 0.0, seg := 4) -> void:
	kind = 1.0
	var off := Vector2(rng.randf(), rng.randf())
	var g: Array = []
	for j in seg + 1:
		for i in seg + 1:
			var a := float(i) / seg
			var b := float(j) / seg
			var bulge := 0.035 * sin(a * PI) * sin(b * PI) + (rng.randf_range(-0.007, 0.007) if i > 0 and i < seg and j > 0 and j < seg else 0.0)
			var n := (out - u * cos(a * PI) * 0.12 * -1.0 * -1.0 - Vector3.UP * cos(b * PI) * 0.10).normalized()
			var rim := minf(minf(a, 1 - a) * w, minf(b, 1 - b) * h)
			var cc := _tone(c, lerpf(0.72, 1.0, clampf(rim / 0.16, 0, 1)) * rng.randf_range(0.97, 1.03))
			cc = cc.lerp(Color(0.46, 0.39, 0.29), damp * (1 - b) * rng.randf_range(0.75, 1.0))
			g.append([o + u * w * a + Vector3.UP * h * b + out * bulge, n, cc, Vector2(w * a, h * b) * 0.5 + off])
	for j in seg:
		for i in seg:
			var q := [g[j * (seg + 1) + i], g[j * (seg + 1) + i + 1], g[(j + 1) * (seg + 1) + i + 1], g[(j + 1) * (seg + 1) + i]]
			_quad(st, q.map(func(p): return p[0]), q.map(func(p): return p[3]), q.map(func(p): return p[2]), out, q.map(func(p): return p[1]))


## A panel whose clay has dropped out, showing the woven hazel rods behind it.
func _broken_daub(st: SurfaceTool, o: Vector3, u: Vector3, out: Vector3, w: float, h: float) -> void:
	kind = 1.0
	var at := func(a: float, b: float, d: float) -> Vector3: return o + u * a + Vector3.UP * b + out * d
	var v := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
	_quad(st, [at.call(0, 0, -0.10), at.call(w, 0, -0.10), at.call(w, h, -0.10), at.call(0, h, -0.10)], v, [DARK, DARK, DARK, DARK], out)
	var n := 30
	var outer: Array = []
	var inner: Array = []
	for i in n:
		var d := Vector2.from_angle(TAU * i / n)
		var k := minf(w / 2 / maxf(absf(d.x), 0.001), h / 2 / maxf(absf(d.y), 0.001))
		outer.append(Vector2(w / 2, h / 2) + d * k)
		inner.append(Vector2(w * 0.54, h * 0.52) + d * minf(k, minf(w, h) * 0.62) * (0.80 + 0.13 * sin(i * 0.63 + 1.0) + 0.09 * sin(i * 1.47) + rng.randf_range(-0.03, 0.03)))
	for i in n:
		var j := (i + 1) % n
		var a := [outer[i], outer[j], inner[j], inner[i]]
		_quad(st, a.map(func(p): return at.call(p.x, p.y, 0.005)), a.map(func(p): return p * 0.5), [_tone(DAUB, 0.75), _tone(DAUB, 0.75), _tone(DAUB, 0.95), _tone(DAUB, 0.95)], out)
		var mid: Vector2 = Vector2(w * 0.54, h * 0.52) - (inner[i] + inner[j]) / 2
		_quad(st, [at.call(inner[i].x, inner[i].y, 0.005), at.call(inner[j].x, inner[j].y, 0.005), at.call(inner[j].x, inner[j].y, -0.05), at.call(inner[i].x, inner[i].y, -0.05)],
			[inner[i] * 0.5, inner[j] * 0.5, inner[j] * 0.5, inner[i] * 0.5], [_tone(DAUB, 1.1), _tone(DAUB, 1.1), _tone(DAUB, 0.55), _tone(DAUB, 0.55)], u * mid.x + Vector3.UP * mid.y)
	kind = 0.0
	var stakes := 5
	for i in stakes:
		var a := w * (i + 0.5) / stakes
		_tube(st, [at.call(a, 0, -0.05), at.call(a, h, -0.05)], [0.016, 0.014], 5, _tone(TIMBER, 1.2))
	var rows := int(h / 0.062)
	for r in rows:
		var pts: Array = []
		var rad: Array = []
		for i in stakes * 2 + 1:
			pts.append(at.call(w * i / (stakes * 2.0), h * (r + 0.5) / rows + rng.randf_range(-0.008, 0.008), -0.05 + (0.022 * (1 if (i / 2 + r) % 2 == 0 else -1) if i % 2 == 1 else 0.0)))
			rad.append(rng.randf_range(0.013, 0.018))
		_tube(st, pts, rad, 4, _vary(Color(0.50, 0.40, 0.28), 0.2))


func _wall_side(st: SurfaceTool, corner: Vector3, u: Vector3, out: Vector3, posts: Array, front: bool) -> void:
	var length: float = posts[-1]
	var at := func(a: float, y: float, d := 0.0) -> Vector3: return corner + u * a + Vector3.UP * y + out * d
	var rail := 1.60
	for i in posts.size() - 1:
		var a: float = posts[i]
		var w: float = posts[i + 1] - a
		if front and i == 3:
			continue
		for up in 2:
			var y0 := SILL + 0.14 if up == 0 else rail
			var h := rail - y0 if up == 0 else PLATE - rail
			if front and i == 0 and up == 0:
				_broken_daub(st, at.call(a, y0), u, out, w, h)
			elif front and i == 4 and up == 0:
				_daub(st, at.call(a, y0), u, out, w, h, DAUB_NEW, 0.1)
			else:
				_daub(st, at.call(a, y0), u, out, w, h, _vary(DAUB, 0.05), 0.55 if up == 0 else 0.0)
	moss = 0.35
	_hewn(st, at.call(-0.12, SILL + 0.09, 0.02), at.call(length + 0.12, SILL + 0.07, 0.02), 0.20, 0.24, _tone(TIMBER, 0.85), Vector3.UP, 5)
	moss = 0.0
	for i in posts.size():
		if i == posts.size() - 1:
			continue   # the next side makes this corner
		_hewn(st, at.call(posts[i], SILL + 0.1, 0.015), at.call(posts[i], PLATE + 0.03, 0.015), 0.22 if i == 0 else 0.16, 0.20 if i == 0 else 0.15, _vary(TIMBER, 0.12), u, 3)
	for i in posts.size() - 1:
		if not (front and i == 3):
			_hewn(st, at.call(posts[i] + 0.05, rail + rng.randf_range(-0.03, 0.03), 0.01), at.call(posts[i + 1] - 0.05, rail + rng.randf_range(-0.03, 0.03), 0.01), 0.13, 0.13, _vary(TIMBER, 0.12), Vector3.UP, 2)
	_hewn(st, at.call(-0.1, PLATE + 0.07, 0.02), at.call(length + 0.1, PLATE + 0.09, 0.02), 0.19, 0.22, _vary(TIMBER, 0.06), Vector3.UP, 5)
	# curved-looking corner braces
	_hewn(st, at.call(0.12, 1.72, 0.03), at.call(posts[1] - 0.1, PLATE - 0.02, 0.03), 0.13, 0.10, _vary(TIMBER, 0.12), u, 3, 0.1, 0.9, 0.05)
	_hewn(st, at.call(length - 0.12, 1.72, 0.03), at.call(posts[-2] + 0.1, PLATE - 0.02, 0.03), 0.13, 0.10, _vary(TIMBER, 0.12), u, 3, 0.1, 0.9, 0.05)


func _roof_point(x: float, s: float, side: float, off: float) -> Vector3:
	var sag := 0.13 * (1.0 - pow(x / 3.5, 2.0)) + 0.05 * sin(x * 1.7 + side) + 0.035 * sin(x * 2.3 + s * 1.4)
	off *= 1.0 - 0.5 * pow(smoothstep(HX - 0.1, HX + 0.45, absf(x)), 2.0)   # rounded ends
	return Vector3(x, RIDGE - s * sin(PITCH) - sag + cos(PITCH) * off, (s * cos(PITCH) + sin(PITCH) * off) * side)


func _thatch(st: SurfaceTool) -> void:
	kind = 2.0
	var x0 := -HX - 0.42
	var x1 := HX + 0.42
	var nx := 34
	var total := (HZ + 0.44) / cos(PITCH)
	var courses := 5
	for side: float in [-1.0, 1.0]:
		moss = 0.85 if side < 0 else 0.35
		var nrm := Vector3(0, cos(PITCH), sin(PITCH) * side)
		var down := Vector3(0, -sin(PITCH), cos(PITCH) * side)
		for k in courses:
			var s0 := total * k / courses - 0.1
			var s1 := total * (k + 1) / courses
			var last := k == courses - 1
			var cols: Array = []
			for i in nx + 1:
				var x := lerpf(x0, x1, float(i) / nx)
				var j := rng.randf_range(-0.045, 0.045) + 0.03 * sin(x * 5.0 + k)
				# [distance down, height above rafters, normal, brightness]
				var prof := [[s0, 0.30, nrm, 0.92], [lerpf(s0, s1, 0.45), 0.325, nrm, 1.0], [s1 - 0.10 + j, 0.34, (nrm + down * 0.2).normalized(), 1.06],
					[s1 + j, 0.25 if last else 0.315, (nrm + down * (1.4 if last else 0.6)).normalized(), 0.96], [s1 - 0.03 + j, 0.02 if last else 0.27, (nrm * 0.3 + down).normalized(), 0.45 if last else 0.72]]
				var fresh := side > 0 and k >= 1 and k <= 3 and x > 0.5 + 0.18 * sin(k * 2.0) and x < 2.0 + 0.2 * sin(k * 3.1)
				var base := STRAW_NEW if fresh else _vary(STRAW, 0.07)
				cols.append(prof.map(func(p): return [_roof_point(x, p[0], side, p[1]), p[2], _tone(base, p[3]), Vector2(x * 0.45, p[0] * 0.45 + p[1] * 0.4)]))
			for i in nx:
				for r in 4:
					var q := [cols[i][r], cols[i + 1][r], cols[i + 1][r + 1], cols[i][r + 1]]
					_quad(st, q.map(func(p): return p[0]), q.map(func(p): return p[3]), q.map(func(p): return p[2]), q[0][1] + q[3][1], q.map(func(p): return p[1]))
		moss = 0.0
		# cut straw at both gable ends, and the shaded underside of the eaves
		for e in [[x0, -1.0], [x1, 1.0]]:
			for r in 8:
				var a := total * r / 8.0
				var b := total * (r + 1) / 8.0
				var c1 := _tone(STRAW, 1.05)
				var c2 := _tone(STRAW, 0.5)
				_quad(st, [_roof_point(e[0], a, side, 0.33), _roof_point(e[0], b, side, 0.33), _roof_point(e[0], b, side, 0.0), _roof_point(e[0], a, side, 0.0)],
					[Vector2(0, a), Vector2(0, b), Vector2(0.3, b), Vector2(0.3, a)], [c1, c1, c2, c2], Vector3(e[1], 0, 0))
		var dk := _tone(STRAW, 0.32)
		_quad(st, [_roof_point(x0, 0, side, 0), _roof_point(x1, 0, side, 0), _roof_point(x1, total, side, 0.02), _roof_point(x0, total, side, 0.02)],
			[Vector2(0, 0), Vector2(3, 0), Vector2(3, 2), Vector2(0, 2)], [dk, dk, dk, dk], -nrm)
	# ridge cap: a saddle of newer, darker straw, pinned with hazel rods
	moss = 0.4
	var rows := [[-0.62, 0.40], [-0.55, 0.47], [-0.18, 0.46], [0.0, 0.50], [0.18, 0.46], [0.55, 0.47], [0.62, 0.40]]
	var grid: Array = []
	for i in nx + 1:
		var x := lerpf(x0 - 0.03, x1 + 0.03, float(i) / nx)
		var line: Array = []
		var scallop := 0.09 * absf(sin(i * PI / 4.0))
		for r in rows:
			var sd := 1.0 if r[0] >= 0 else -1.0
			var s: float = absf(r[0]) + (scallop if absf(r[0]) > 0.5 else 0.0)
			var p := _roof_point(x, s, sd, r[1])
			if r[0] == 0.0:
				p = Vector3(x, _roof_point(x, 0, 1, 0.92).y, 0)
			var n := Vector3(0, cos(PITCH), sin(PITCH) * sd) if r[0] != 0.0 else Vector3.UP
			line.append([p, n, _tone(_vary(Color(0.45, 0.395, 0.29), 0.06), 0.62 if absf(r[0]) > 0.6 else 1.05), Vector2(x * 0.45, r[0] * 0.45)])
		grid.append(line)
	for i in nx:
		for r in rows.size() - 1:
			var q := [grid[i][r], grid[i + 1][r], grid[i + 1][r + 1], grid[i][r + 1]]
			_quad(st, q.map(func(p): return p[0]), q.map(func(p): return p[3]), q.map(func(p): return p[2]), q[0][1] + q[2][1], q.map(func(p): return p[1]))
	moss = 0.0
	kind = 0.0
	for side: float in [-1.0, 1.0]:
		for s in [0.24, 0.50]:
			var pts: Array = []
			for i in 9:
				pts.append(_roof_point(lerpf(x0, x1, i / 8.0), s, side, 0.485))
			_tube(st, pts, [0.018, 0.018, 0.018, 0.018, 0.018, 0.018, 0.018, 0.018, 0.018], 4, Color(0.42, 0.33, 0.22))
		for i in 14:
			var xa := lerpf(x0, x1, i / 14.0)
			var xb := lerpf(x0, x1, (i + 1) / 14.0)
			_tube(st, [_roof_point(xa, 0.24 if i % 2 == 0 else 0.50, side, 0.488), _roof_point(xb, 0.50 if i % 2 == 0 else 0.24, side, 0.488)], [0.013, 0.013], 4, Color(0.45, 0.35, 0.23))


func _study_house() -> void:
	var st := _st()
	# stone footing
	kind = 1.0
	_block(st, Transform3D(Basis.IDENTITY, Vector3(0, 0.26, 0)), Vector3(2 * HX - 0.06, 0.60, 2 * HZ - 0.06), _tone(STONE, 0.33), 0.0, 0.01, 1.0, 1.0)
	moss = 0.85
	for s in [[Vector3(-HX, 0, HZ), Vector3.RIGHT, 2 * HX], [Vector3(HX, 0, HZ), Vector3.FORWARD, 2 * HZ], [Vector3(HX, 0, -HZ), Vector3.LEFT, 2 * HX], [Vector3(-HX, 0, -HZ), Vector3.BACK, 2 * HZ]]:
		var x := -0.12
		while x < s[2]:
			var w := rng.randf_range(0.34, 0.75)
			var yaw := atan2(-s[1].z, s[1].x)
			if rng.randf() < 0.45:
				_stone(st, s[0] + s[1] * (x + w / 2) + Vector3(0, 0.02, 0), Vector3(w * 1.03, 0.36, 0.42), yaw, 0.03)
				_stone(st, s[0] + s[1] * (x + w / 2) + Vector3(0, 0.35, 0), Vector3(w * 1.02, 0.34, 0.38), yaw, 0.03)
			else:
				_stone(st, s[0] + s[1] * (x + w / 2) + Vector3(0, 0.18, 0), Vector3(w * 1.03, 0.68, 0.41), yaw, 0.03)
			x += w
	moss = 0.0
	_wall_side(st, Vector3(-HX, 0, HZ), Vector3.RIGHT, Vector3.BACK, [0.0, 1.2, 2.4, 3.3, 4.4, 6.0], true)
	_wall_side(st, Vector3(HX, 0, HZ), Vector3.FORWARD, Vector3.RIGHT, [0.0, 1.4, 2.8, 4.2], false)
	_wall_side(st, Vector3(HX, 0, -HZ), Vector3.LEFT, Vector3.FORWARD, [0.0, 1.5, 3.0, 4.5, 6.0], false)
	_wall_side(st, Vector3(-HX, 0, -HZ), Vector3.BACK, Vector3.LEFT, [0.0, 1.4, 2.8, 4.2], false)
	# gables: weathered boards, a smoke hole at the top
	for e: float in [-1.0, 1.0]:
		var bw := 0.35
		for i in 12:
			var z := -HZ + bw * (i + 0.5)
			var top := RIDGE - absf(z) * tan(PITCH) - 0.05
			if absf(z) < 0.2:
				top -= 0.42
			if top - PLATE > 0.2:
				_hewn(st, Vector3(e * HX, PLATE + 0.1, z), Vector3(e * HX, top, z), bw * 0.985, 0.07, _vary(TIMBER_GREY, 0.14), Vector3.BACK, 1, 0.04, 1.0, 0.0)
		var v := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
		_tri(st, [Vector3(e * (HX - 0.05), PLATE, -HZ), Vector3(e * (HX - 0.05), PLATE, HZ), Vector3(e * (HX - 0.05), RIDGE, 0)], v, [DARK, DARK, DARK], Vector3(e, 0, 0))
		_hewn(st, Vector3(e * (HX + 0.06), PLATE + 1.05, -1.2), Vector3(e * (HX + 0.06), PLATE + 1.02, 1.2), 0.15, 0.08, TIMBER, Vector3.UP, 2)
	# door bay: x from 0.3 to 1.4
	kind = 1.0
	var zq := HZ - 0.07
	var v4 := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
	_quad(st, [Vector3(0.3, SILL, zq), Vector3(1.4, SILL, zq), Vector3(1.4, PLATE, zq), Vector3(0.3, PLATE, zq)], v4, [DARK, DARK, DARK, DARK], Vector3.BACK)
	for i in 5:
		var x := 0.47 + 0.19 * i
		_hewn(st, Vector3(x, SILL + 0.14, HZ - 0.02), Vector3(x, 2.46 + rng.randf_range(-0.015, 0.015), HZ - 0.02), 0.185, 0.05, _vary(Color(0.40, 0.335, 0.265), 0.13), Vector3.RIGHT, 2, 0.03, 1.0, 0.0)
	_hewn(st, Vector3(0.36, 2.54, HZ + 0.02), Vector3(1.34, 2.55, HZ + 0.02), 0.14, 0.15, TIMBER, Vector3.UP, 2)
	kind = 1.0
	for y in [1.05, 2.1]:
		_block(st, Transform3D(Basis.IDENTITY, Vector3(0.74, y, HZ + 0.018)), Vector3(0.66, 0.06, 0.018), ROUGH_IRON, 0.02, 0.2, 0.9, 1.3)
	_block(st, Transform3D(Basis.IDENTITY, Vector3(1.2, 1.55, HZ + 0.03)), Vector3(0.05, 0.16, 0.04), ROUGH_IRON, 0.05, 0.3, 0.9, 1.3)
	moss = 0.5
	_stone(st, Vector3(0.86, 0.30, HZ + 0.36), Vector3(1.15, 0.34, 0.46), 0.0, 0.02)
	_stone(st, Vector3(0.82, 0.08, HZ + 0.72), Vector3(1.45, 0.26, 0.60), 0.03, 0.02)
	moss = 0.0
	# window with one shutter, bay 1 upper
	kind = 1.0
	_block(st, Transform3D(Basis.IDENTITY, Vector3(-1.2, 2.1, HZ + 0.025)), Vector3(0.60, 0.62, 0.05), DARK, 0.0, 0.05, 1.0, 1.0)
	for x in [-1.52, -0.88]:
		_hewn(st, Vector3(x, 1.74, HZ + 0.05), Vector3(x, 2.46, HZ + 0.05), 0.08, 0.09, TIMBER, Vector3.RIGHT, 1)
	for y in [1.77, 2.43]:
		_hewn(st, Vector3(-1.58, y, HZ + 0.055), Vector3(-0.82, y, HZ + 0.055), 0.08, 0.11, TIMBER, Vector3.UP, 1)
	_hewn(st, Vector3(-1.2, 1.78, HZ + 0.05), Vector3(-1.2, 2.42, HZ + 0.05), 0.045, 0.045, TIMBER, Vector3.RIGHT, 1)
	for i in 3:
		_hewn(st, Vector3(-1.68 - 0.17 * i, 1.80, HZ + 0.10 + 0.02 * i), Vector3(-1.68 - 0.17 * i, 2.42, HZ + 0.10 + 0.02 * i), 0.165, 0.035, _vary(TIMBER_GREY, 0.12), Vector3.RIGHT, 1, 0.03, 1.0, 0.0)
	_hewn(st, Vector3(-1.62, 2.12, HZ + 0.13), Vector3(-2.08, 2.12, HZ + 0.17), 0.07, 0.03, TIMBER, Vector3.UP, 1)
	# an old prop holding up the tired corner
	_hewn(st, Vector3(-HX - 0.95, -0.1, HZ - 0.5), Vector3(-HX - 0.06, 2.35, HZ - 0.5), 0.15, 0.15, TIMBER_GREY, Vector3.BACK, 3)
	_thatch(st)
	_scene("house", Node3D.new(), [_mi("Mesh", _mesh("house", [[st, "painted"]]))])


# ------------------------------------------------------------------ crude axe

func _end_grain(st: SurfaceTool, c: Vector3, r: float, col: Color) -> void:
	# year rings on a sawn top
	var sides := 18
	var prev: Array = []
	for ring in 13:
		var k := pow(ring / 12.0, 0.85)
		var cur: Array = []
		for s in sides + 1:
			var a := TAU * (s % sides) / sides
			cur.append(c + Vector3(cos(a), 0, sin(a)) * r * k * (1.0 + 0.05 * sin(a * 3.0) * (1.0 - k)))
		if ring > 0:
			var c0 := _tone(col, [0.80, 0.97, 0.91, 1.0, 0.92, 1.02, 0.94, 1.0, 0.91, 1.03, 0.95, 1.0][ring - 1])
			for s in sides:
				_quad(st, [prev[s], prev[s + 1], cur[s + 1], cur[s]], [prev[s], prev[s + 1], cur[s + 1], cur[s]].map(func(p): return Vector2(p.x, p.z) * 1.2), [c0, c0, c0, c0], Vector3.UP)
		prev = cur


func _study_axe() -> void:
	# grip at the origin, handle +Y, edge -Z, like axe.tscn in the first set
	var st := _st()
	kind = 0.0
	var pts: Array = []
	var rad: Array = []
	for i in 13:   # a split branch, shaved by hand: never quite straight or round
		var k := i / 12.0
		var knot := 0.0035 if i in [4, 8] else 0.0
		pts.append(Vector3(0.004 * sin(k * 9.0), lerpf(-0.17, 0.63, k), 0.013 * sin(k * 5.2 + 0.6) * (1.0 - k * k)))
		rad.append(lerpf(0.0215, 0.0205, k) + knot + rng.randf_range(-0.0008, 0.0008) + (0.006 if i == 0 else 0.0))
	_tube(st, pts, rad, 10, Color(0.43, 0.37, 0.295), Color(0.64, 0.54, 0.40), Color(0.64, 0.54, 0.40))
	# wooden wedge driven into the top
	_block(st, Transform3D(Basis.IDENTITY, Vector3(0, 0.632, 0)), Vector3(0.007, 0.02, 0.034), Color(0.33, 0.27, 0.20), 0.05)
	kind = 1.0
	# hand-forged head: slices from back to edge, each with 9 points up its side
	var y0 := 0.545
	var sl := [[0.050, -0.034, 0.032, 0.024], [0.036, -0.043, 0.039, 0.033], [0.0, -0.046, 0.040, 0.035], [-0.034, -0.043, 0.036, 0.030], [-0.062, -0.041, 0.030, 0.0185],
		[-0.092, -0.053, 0.033, 0.0145], [-0.122, -0.074, 0.040, 0.0115], [-0.150, -0.095, 0.048, 0.0085], [-0.170, -0.106, 0.054, 0.0055], [-0.186, -0.108, 0.055, 0.0008]]
	var rows := 8
	var dent: Array = []
	for i in sl.size() * (rows + 1):
		dent.append(rng.randf_range(-0.0016, 0.0016))
	var bite: Array = []
	for r in rows + 1:
		bite.append(0.007 if r == 5 else (0.004 if r == 2 else rng.randf_range(0.0, 0.0015)))
	for sx: float in [-1.0, 1.0]:
		var g: Array = []
		for i in sl.size():
			var e: Array = sl[i]
			for r in rows + 1:
				var b := float(r) / rows
				var round_ := sqrt(maxf(0.0, 1.0 - pow(absf(b * 2.0 - 1.0), 5.0)))
				var x: float = e[3] * round_ + (dent[i * (rows + 1) + r] if i < 8 and r > 0 and r < rows else 0.0) * round_
				var z: float = e[0]
				if i >= 7:   # curved, nicked cutting edge
					z += -0.010 * (1.0 - pow(b * 2.0 - 1.0, 2.0)) * (i - 6) / 3.0 + (bite[r] if i == 9 else 0.0)
				g.append(Vector3(x * sx, y0 + lerpf(e[1], e[2], b), z))
		var w := rows + 1
		var nr := func(i: int, r: int) -> Vector3:
			var du: Vector3 = g[mini(i + 1, sl.size() - 1) * w + r] - g[maxi(i - 1, 0) * w + r]
			var dv: Vector3 = g[i * w + mini(r + 1, rows)] - g[i * w + maxi(r - 1, 0)]
			var n := du.cross(dv).normalized()
			return n if n.x * sx > 0 else -n
		for i in sl.size() - 1:
			for r in rows:
				var ids := [[i, r], [i + 1, r], [i + 1, r + 1], [i, r + 1]]
				var q := ids.map(func(p): return g[p[0] * w + p[1]])
				var cols := ids.map(func(p):
					var br: float = [0.95, 0.98, 0.85, 0.95, 0.80, 0.95, 1.02, 1.12, 1.45, 2.05][p[0]]
					if i == 7:
						br = 1.12 if p[0] == 7 else 1.2
					if p[1] == 0 or p[1] == rows:
						br *= 1.25
					return _tone(ROUGH_IRON, br).lerp(Color(0.36, 0.24, 0.16), 0.28 if p[0] in [2, 4, 5] and p[1] % 3 == 1 else 0.0))
				_quad(st, q, q.map(func(p): return Vector2(p.z, p.y) * 3.2), cols, Vector3(sx, 0, 0), ids.map(func(p): return nr.call(p[0], p[1])))
	_block(st, Transform3D(Basis.IDENTITY, Vector3(0, y0 - 0.001, 0.046)), Vector3(0.046, 0.060, 0.014), _tone(ROUGH_IRON, 1.05), 0.05, 0.3, 0.9, 1.25)
	# flat hide strips: a tight grip, and a lashing that keeps the loose head on
	kind = 0.0
	for spec in [[-0.115, 0.035, 11, 0.0218], [0.452, 0.492, 4, 0.0222]]:
		for i in spec[2]:
			var y := lerpf(spec[0], spec[1], float(i) / (spec[2] - 1))
			var c := _vary(HIDE, 0.18)
			var half := 0.0068
			for s in 9:
				var a0 := TAU * s / 9.0
				var a1 := TAU * (s + 1) / 9.0
				var p := func(a: float, up: float, rr: float) -> Vector3:
					return Vector3(cos(a) * rr, y + up + a / TAU * 0.006 - 0.003, sin(a) * rr + 0.013 * sin((y + 0.17) / 0.8 * 5.2 + 0.6))
				var n0 := Vector3(cos(a0), 0, sin(a0))
				var n1 := Vector3(cos(a1), 0, sin(a1))
				var r1: float = spec[3] + 0.0035
				for h in 2:   # two sloped faces, so every turn has a soft ridge
					var u0 := -half if h == 0 else 0.0
					var u1 := 0.0 if h == 0 else half
					var ra: float = r1 - 0.003 if h == 0 else r1
					var rb: float = r1 if h == 0 else r1 - 0.003
					var up := Vector3(0, -0.5 if h == 0 else 0.5, 0)
					var ca := _tone(c, 0.6 if h == 0 else 1.15)
					var cb := _tone(c, 1.15 if h == 0 else 0.6)
					_quad(st, [p.call(a0, u0, ra), p.call(a1, u0, ra), p.call(a1, u1, rb), p.call(a0, u1, rb)], [Vector2(0, a0), Vector2(0, a1), Vector2(0.1, a1), Vector2(0.1, a0)], [ca, ca, cb, cb], n0 + n1, [n0 + up, n1 + up, n1 + up, n0 + up])
	for sx: float in [-1.0, 1.0]:
		_tube(st, [Vector3(0.020 * sx, 0.478, 0.018), Vector3(0.0375 * sx, 0.545, -0.004), Vector3(0.018 * sx, 0.603, -0.018)], [0.005, 0.005, 0.005], 5, HIDE)
		_tube(st, [Vector3(0.020 * sx, 0.478, -0.020), Vector3(0.0385 * sx, 0.545, 0.004), Vector3(0.018 * sx, 0.603, 0.016)], [0.005, 0.005, 0.005], 5, _tone(HIDE, 0.8))
	_tube(st, [Vector3(0.02, 0.455, 0.012), Vector3(0.036, 0.42, 0.02), Vector3(0.034, 0.375, 0.026), Vector3(0.042, 0.345, 0.024)], [0.0045, 0.004, 0.0035, 0.002], 4, HIDE)
	_scene("axe_crude", Node3D.new(), [_mi("Mesh", _mesh("axe_crude", [[st, "painted"]]))])
	# chopping block, only so the axe has somewhere to be
	var b := _st()
	kind = 3.0
	moss = 0.4
	_tube(b, [Vector3(0, -0.1, 0), Vector3(0, 0.25, 0), Vector3(0.01, 0.475, 0), Vector3(0.01, 0.50, 0)], [0.32, 0.28, 0.272, 0.255], 18, Color(0.43, 0.385, 0.325), null, null, 0.2, 0.7)
	moss = 0.0
	kind = 1.0
	_end_grain(b, Vector3(0.01, 0.499, 0), 0.272, Color(0.56, 0.49, 0.38))
	for i in 8:   # old cuts
		var ca2 := rng.randf_range(-0.5, 0.5)
		_block(b, Transform3D(Basis(Vector3.UP, ca2), Vector3(rng.randf_range(-0.13, 0.13), 0.497, rng.randf_range(-0.13, 0.13))), Vector3(rng.randf_range(0.06, 0.14), 0.012, 0.007), Color(0.26, 0.21, 0.16), 0.0, 0.1, 1.0, 1.0)
	kind = 0.0
	for i in 16:   # wood chips
		var an := rng.randf() * TAU
		var d := rng.randf_range(0.36, 0.95)
		_block(b, Transform3D(Basis.from_euler(Vector3(rng.randf_range(-0.3, 0.3), an * 3.0, rng.randf_range(-0.3, 0.3))), Vector3(cos(an) * d, 0.005, sin(an) * d)), Vector3(rng.randf_range(0.03, 0.05), 0.010, rng.randf_range(0.06, 0.12)), _vary(Color(0.62, 0.53, 0.40), 0.15), 0.15, 0.2)
	_scene("chopping_block", Node3D.new(), [_mi("Mesh", _mesh("chopping_block", [[b, "painted"]]))])


# ------------------------------------------------------------------ ground and light

func _gy(x: float, z: float) -> float:
	var d := Vector2(x, z).length()
	var calm := smoothstep(6.0, 26.0, d)
	return hn.get_noise_2d(x, z) * 1.6 * calm + hn.get_noise_2d(x * 5, z * 5) * 0.05 + smoothstep(30.0, 140.0, d) * (6.0 + 13.0 * hn.get_noise_2d(x * 0.35 + 70, z * 0.35))


func _path(x: float, z: float) -> float:
	# from the door, past the chopping block, away between wall and oak
	var best := 0.0
	var p := Vector2(x, z)
	var line := [Vector2(0.85, 2.6), Vector2(0.9, 5.0), Vector2(0.2, 8.0), Vector2(-1.6, 11.5), Vector2(-2.6, 17.0), Vector2(-1.0, 26.0)]
	for i in line.size() - 1:
		var c := Geometry2D.get_closest_point_to_segment(p, line[i], line[i + 1])
		best = maxf(best, 1.0 - smoothstep(0.35, 1.5, p.distance_to(c)))
	best = maxf(best, 1.0 - smoothstep(0.7, 2.4, p.distance_to(Vector2(0.9, 3.7))))
	best = maxf(best, 0.85 * (1.0 - smoothstep(0.4, 1.3, p.distance_to(Vector2(-1.9, 4.6)))))
	# drip line under the eaves
	var q := p.abs() - Vector2(HX + 0.5, HZ + 0.55)
	best = maxf(best, 0.62 * (1.0 - smoothstep(0.1, 0.6, absf(maxf(q.x, q.y)))))
	return best


func _blades(count: int, h: Vector2, wid: Vector2, lean: Vector2, bent: bool) -> SurfaceTool:
	var t := _st()
	var w := [Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]
	for i in count:
		var ang := TAU * i / count + rng.randf_range(-0.5, 0.5)
		var d := Vector3(cos(ang), 0, sin(ang))
		var side := d.cross(Vector3.UP).normalized() * rng.randf_range(wid.x, wid.y)
		var hh := rng.randf_range(h.x, h.y)
		var p0 := d * rng.randf_range(0.0, 0.06)
		var p1 := p0 + d * 0.025 + Vector3.UP * hh * 0.6
		var p2 := p0 + d * rng.randf_range(lean.x, lean.y) + Vector3.UP * hh
		if bent:
			_quad(t, [p0 - side, p0 + side, p1 + side * 0.8, p1 - side * 0.8], [Vector2(0, 0), Vector2(1, 0), Vector2(1, 0.6), Vector2(0, 0.6)], w, d)
			_tri(t, [p1 - side * 0.8, p1 + side * 0.8, p2], [Vector2(0, 0.6), Vector2(1, 0.6), Vector2(0.5, 1)], w, d)
		else:
			_tri(t, [p0 - side * 1.3, p0 + side * 1.3, p2], [Vector2(0, 0), Vector2(1, 0), Vector2(0.5, 1)], w, d)
	return t


func _leaf_card(t: SurfaceTool, root: Vector3, dir: Vector3, length: float, width: float, rise: float, c: Color) -> void:
	# folded leaf, 4 triangles
	var side := dir.cross(Vector3.UP).normalized() * width
	var mid := root + dir * length * 0.5 + Vector3.UP * rise
	var tip := root + dir * length + Vector3.UP * rise * 0.55
	var fold := Vector3.UP * width * 0.35
	for s: float in [-1.0, 1.0]:
		var cc := _tone(c, 1.0 if s > 0 else 0.84)
		_tri(t, [root, mid + side * s + fold, mid], [Vector2.ZERO, Vector2(0, 0.2), Vector2(0, 0.2)], [_tone(cc, 0.7), cc, _tone(cc, 1.12)], Vector3.UP)
		_tri(t, [mid, mid + side * s + fold, tip], [Vector2(0, 0.2), Vector2(0, 0.2), Vector2(0, 0.2)], [_tone(cc, 1.12), cc, cc], Vector3.UP)


func _scatter(name: String, st: SurfaceTool, m: String, spots: Array) -> MultiMeshInstance3D:
	var mesh := _mesh(name, [[st, m]])
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = spots.size()
	for i in spots.size():
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * spots[i][1]), spots[i][0]))
	_save(mm, "meshes/%s_field.res" % name)
	counts["%s field (%d)" % [name, spots.size()]] = spots.size() * counts[name]
	var n := MultiMeshInstance3D.new()
	n.name = name.to_pascal_case()
	n.multimesh = mm
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return n


## Random places in a ring around the study. patch: 0 = everywhere, 1 = only in dense patches.
func _spots(want: int, r0: float, r1: float, patch: float, scale_: Vector2, off := 0.0) -> Array:
	var out: Array = []
	var guard := 0
	while out.size() < want and guard < want * 25:
		guard += 1
		var r := sqrt(lerpf(r0 * r0, r1 * r1, rng.randf()))
		var an := rng.randf() * TAU
		var x := cos(an) * r
		var z := sin(an) * r + 5.0
		if absf(x) < HX + 0.25 and absf(z) < HZ + 0.25:
			continue
		var p := hn.get_noise_2d(x * 9.0 + off, z * 9.0) * 0.9 + 0.5
		if p < rng.randf() * patch or _path(x, z) > rng.randf_range(0.15, 0.55):
			continue
		out.append([Vector3(x, _gy(x, z) - 0.01 - _path(x, z) * 0.05, z), lerpf(scale_.x, scale_.y, clampf(p, 0, 1)) * rng.randf_range(0.8, 1.2)])
	return out


func _ground_cover() -> Array:
	var out: Array = []
	# near grass has bent blades, far grass one triangle per blade
	out.append(_scatter("grass_near", _blades(6, Vector2(0.10, 0.24), Vector2(0.006, 0.010), Vector2(0.05, 0.14), true), "grass", _spots(4300, 0.0, 10.5, 0.7, Vector2(0.55, 1.25))))
	out.append(_scatter("grass_far", _blades(6, Vector2(0.12, 0.24), Vector2(0.009, 0.014), Vector2(0.05, 0.13), false), "grass", _spots(6200, 10.0, 24.0, 0.7, Vector2(0.7, 1.35))))
	# seed heads
	var s := _st()
	for i in 4:
		var a := TAU * i / 4.0 + rng.randf_range(-0.6, 0.6)
		var d := Vector3(cos(a), 0, sin(a))
		var side := d.cross(Vector3.UP) * 0.0035
		var h := rng.randf_range(0.34, 0.52)
		var top := d * rng.randf_range(0.05, 0.12) + Vector3.UP * h
		var c := Color(0.50, 0.47, 0.31)
		_tri(s, [-side, side, top], [Vector2.ZERO, Vector2.ZERO, Vector2(0, 1.4)], [_tone(c, 0.7), _tone(c, 0.7), c], d)
		var hs := side * 3.2
		var cc := Color(0.56, 0.49, 0.35)
		_quad(s, [top - Vector3.UP * 0.03, top + hs + Vector3.UP * 0.02, top + d * 0.02 + Vector3.UP * 0.10, top - hs + Vector3.UP * 0.02], [Vector2(0, 1.4), Vector2(0, 1.5), Vector2(0, 1.6), Vector2(0, 1.5)], [cc, cc, _tone(cc, 1.15), cc], d)
	out.append(_scatter("seed_grass", s, "plant", _spots(520, 1.0, 16.0, 1.3, Vector2(0.75, 1.2), 300.0)))
	# broad-leaved weeds (dock, plantain)
	var w := _st()
	for i in 7:
		var a := TAU * i / 7.0 + rng.randf_range(-0.3, 0.3)
		_leaf_card(w, Vector3.ZERO, Vector3(cos(a), 0, sin(a)), rng.randf_range(0.11, 0.19), rng.randf_range(0.022, 0.034), rng.randf_range(0.03, 0.08), _vary(Color(0.32, 0.41, 0.23), 0.12))
	out.append(_scatter("weed", w, "plant", _spots(420, 0.5, 14.0, 1.1, Vector2(0.7, 1.3), 90.0)))
	# clover mats
	var cl := _st()
	for i in 12:
		var a := rng.randf() * TAU
		var o := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.16) + Vector3.UP * rng.randf_range(0.03, 0.06)
		var g := _vary(Color(0.31, 0.43, 0.25), 0.12)
		for k in 3:
			var b := TAU * k / 3.0 + a
			var d := Vector3(cos(b), 0, sin(b))
			var sd := d.cross(Vector3.UP) * 0.013
			_tri(cl, [o, o + d * 0.028 + sd, o + d * 0.028 - sd], [Vector2.ZERO, Vector2(0, 0.1), Vector2(0, 0.1)], [_tone(g, 0.8), g, _tone(g, 1.1)], Vector3.UP)
	out.append(_scatter("clover", cl, "plant", _spots(480, 0.5, 12.0, 1.2, Vector2(0.8, 1.4), 500.0)))
	# a few small white flowers
	var fl := _st()
	for i in 3:
		var o := Vector3(rng.randf_range(-0.07, 0.07), 0, rng.randf_range(-0.07, 0.07))
		var h := rng.randf_range(0.13, 0.24)
		var top := o + Vector3(rng.randf_range(-0.02, 0.02), h, rng.randf_range(-0.02, 0.02))
		var gr := Color(0.33, 0.40, 0.23)
		_tri(fl, [o - Vector3(0.003, 0, 0), o + Vector3(0.003, 0, 0), top], [Vector2.ZERO, Vector2.ZERO, Vector2(0, 0.8)], [gr, gr, gr], Vector3.BACK)
		for k in 6:
			var b := TAU * k / 6.0
			var b2 := TAU * (k + 0.75) / 6.0
			var pc := Color(0.80, 0.79, 0.72)
			_tri(fl, [top, top + Vector3(cos(b) * 0.017, 0.003, sin(b) * 0.017), top + Vector3(cos(b2) * 0.017, 0.003, sin(b2) * 0.017)], [Vector2(0, 0.8), Vector2(0, 0.8), Vector2(0, 0.8)], [Color(0.66, 0.54, 0.24), pc, pc], Vector3.UP)
	out.append(_scatter("flowers", fl, "plant", _spots(190, 1.0, 13.0, 1.5, Vector2(0.8, 1.2), 700.0)))
	# last year's oak leaves, thick under the tree, a few blown to the door
	var dl := _st()
	for i in 5:
		var a := rng.randf() * TAU
		var o := Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(0.012, 0.03), rng.randf_range(-0.2, 0.2))
		_leaf_card(dl, o, Vector3(cos(a), 0, sin(a)), rng.randf_range(0.06, 0.09), rng.randf_range(0.015, 0.022), 0.012, _vary([Color(0.39, 0.30, 0.20), Color(0.44, 0.36, 0.24), Color(0.34, 0.27, 0.20)][i % 3], 0.12))
	var ds: Array = []
	for i in 420:
		var near := i < 340
		var a := rng.randf() * TAU
		var r := (4.6 if near else 9.0) * pow(rng.randf(), 0.7)
		var c := Vector2(-8.2, -0.8) if near else Vector2(-1.0, 5.0)
		var p := c + Vector2(cos(a), sin(a)) * r
		if absf(p.x) < HX + 0.3 and absf(p.y) < HZ + 0.3:
			continue
		ds.append([Vector3(p.x, _gy(p.x, p.y) - _path(p.x, p.y) * 0.05, p.y), rng.randf_range(0.8, 1.3)])
	out.append(_scatter("dead_leaves", dl, "plant", ds))
	return out

func _study_ground() -> void:
	var axis: Array = []
	for i in range(-20, 21):
		axis.append(float(i) * 0.8)
	var a := 16.0
	var step_ := 1.0
	while a < 170.0:
		step_ *= 1.28
		a += step_
		axis.append(a)
		axis.push_front(-a)
	var st := _st()
	var n := axis.size()
	var vert := func(i: int, j: int) -> Array:
		var x: float = axis[i]
		var z: float = axis[j]
		var nn := Vector3(_gy(x - 0.4, z) - _gy(x + 0.4, z), 0.8, _gy(x, z - 0.4) - _gy(x, z + 0.4)).normalized()
		var w := _path(x, z)
		return [Vector3(x, _gy(x, z) - w * 0.05, z), nn, Color(w, 0, 0)]
	var g: Array = []
	for j in n:
		for i in n:
			g.append(vert.call(i, j))
	for j in n - 1:
		for i in n - 1:
			var q := [g[j * n + i], g[j * n + i + 1], g[(j + 1) * n + i + 1], g[(j + 1) * n + i]]
			_quad(st, q.map(func(p): return p[0]), [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], q.map(func(p): return p[2]), Vector3.UP, q.map(func(p): return p[1]))
	var land := _mi("Land", _mesh("ground", [[st, "ground"]]))
	land.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var plants := _ground_cover()
	# distant wood edge
	var fm := MultiMesh.new()
	fm.transform_format = MultiMesh.TRANSFORM_3D
	fm.mesh = load(OUT + "meshes/oak_far.res")
	fm.instance_count = 70
	for i in 70:
		var an2 := rng.randf() * TAU
		an2 = snappedf(an2, 0.7) + rng.randf_range(-0.22, 0.22)
		var r2 := rng.randf_range(42, 95)
		var x3 := cos(an2) * r2
		var z3 := sin(an2) * r2
		fm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.8, 1.35)), Vector3(x3, _gy(x3, z3), z3)))
	_save(fm, "meshes/far_wood.res")
	counts["far wood (70 trees)"] = 70 * counts["oak_far"]
	var fw := MultiMeshInstance3D.new()
	fw.name = "FarWood"
	fw.multimesh = fm
	fw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# pebbles, and the footing of an older house, sunk in the grass
	var o := _st()
	kind = 1.0
	moss = 1.0
	for seg in [[Vector2(4.6, -3.5), Vector2(8.6, -2.7)], [Vector2(8.6, -2.7), Vector2(9.0, 0.6)]]:
		var dir: Vector2 = (seg[1] - seg[0]).normalized()
		var x4 := 0.0
		while x4 < seg[0].distance_to(seg[1]):
			var w4 := rng.randf_range(0.4, 0.8)
			if rng.randf() < 0.8:
				var p4: Vector2 = seg[0] + dir * (x4 + w4 / 2)
				_stone(o, Vector3(p4.x, _gy(p4.x, p4.y) + rng.randf_range(-0.06, 0.1), p4.y), Vector3(w4, 0.42, 0.45), atan2(-dir.y, dir.x), 0.09)
			x4 += w4
	moss = 0.2
	for i in 26:
		var z5 := rng.randf_range(2.9, 12.0)
		var x5 := rng.randf_range(-3.0, 3.0)
		var s5 := rng.randf_range(0.03, 0.09)
		if _path(x5, z5) > 0.2:
			_stone(o, Vector3(x5, _gy(x5, z5) - 0.03, z5), Vector3(s5 * 1.4, s5, s5 * 1.1), rng.randf() * TAU, 0.2)
	moss = 0.0
	_scene("ground_study", Node3D.new(), [land] + plants + [fw, _mi("OldStones", _mesh("old_stones", [[o, "painted"]]))])


	var sky := Sky.new()
	sky.sky_material = mat["sky"]
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 0.62
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.tonemap_white = 1.35
	e.fog_enabled = true
	e.fog_light_color = Color(0.68, 0.76, 0.82)
	e.fog_density = 0.0019
	e.fog_sky_affect = 0.0
	_save(e, "materials/heartland_light.tres")
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-33, -52, 0)
	sun.light_color = Color(1.0, 0.955, 0.875)
	sun.light_energy = 1.7
	sun.shadow_enabled = true
	sun.shadow_blur = 1.4
	sun.shadow_normal_bias = 3.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 40.0
	var we := WorldEnvironment.new()
	we.name = "Environment"
	we.environment = e
	_scene("light", Node3D.new(), [sun, we])
