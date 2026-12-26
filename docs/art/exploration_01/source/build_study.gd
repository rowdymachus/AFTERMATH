extends "study_base.gd"
## Visual exploration for owner review: one oak, rock, house, stone wall, axe, ground.

const TIMBER := Color(0.335, 0.285, 0.235)
const TIMBER_GREY := Color(0.47, 0.41, 0.34)
const DAUB := Color(0.74, 0.68, 0.565)
const DAUB_NEW := Color(0.74, 0.625, 0.46)
const STONE := Color(0.60, 0.585, 0.54)
const STRAW := Color(0.50, 0.43, 0.30)
const STRAW_NEW := Color(0.60, 0.515, 0.34)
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

func _strokes(count: int, len_: Vector2, wid: Vector2, ang: Vector2, val: Vector2, alpha: float, start := 0.5) -> PackedFloat32Array:
	var n := 512
	var a := PackedFloat32Array()
	a.resize(n * n)
	a.fill(start)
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
	_shader("foliage", {"leaf_tex": tex["leaves"], "wind": 0.04})
	var pal := {"noise_tex": tex["noise"], "grass_dark": Color(0.235, 0.29, 0.165), "grass_light": Color(0.43, 0.455, 0.265),
		"earth": Color(0.44, 0.355, 0.255), "worn": PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO])}
	_shader("grass", pal)
	pal["paint_tex"] = tex["paint"]
	_shader("ground", pal)
	_shader("sky", {"noise_tex": tex["noise"], "top_color": Color(0.36, 0.50, 0.63), "horizon_color": Color(0.79, 0.80, 0.75),
		"below_color": Color(0.42, 0.40, 0.30), "cloud_color": Color(0.93, 0.89, 0.81), "cloud_cover": 0.52})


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
		[Vector3(-2.7, 4.3, 0.4), 1.45, 0.66], [Vector3(-1.5, 5.6, -0.7), 1.55, 0.70], [Vector3(0.4, 6.7, 0.0), 1.65, 0.68],
		[Vector3(2.0, 5.7, 0.5), 1.50, 0.68], [Vector3(3.5, 4.5, -0.1), 1.30, 0.62], [Vector3(0.6, 5.0, 1.9), 1.35, 0.64],
		[Vector3(0.5, 5.2, -2.1), 1.45, 0.66], [Vector3(-1.3, 4.6, 2.0), 1.05, 0.62],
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
	# a broken, dead branch
	_limb(t, [Vector3(0.22, 1.95, 0.2), Vector3(0.75, 2.25, 0.75), Vector3(1.05, 2.65, 1.0)], 0.13, 0.075, 6, Color(0.55, 0.51, 0.45))
	moss = 0.0
	var f := _st()
	_foliage(f, clumps, 3.4, 1.05)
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
	for i in 9:
		var a := TAU * i / 9.0 + rng.randf_range(-0.3, 0.3)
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
		var n: Array = f.map(func(i): return ns[i].normalized())
		var out: Vector3 = n[0] + n[1] + n[2]
		var ax := out.abs().max_axis_index()
		var cols: Array = f.map(func(i):
			var p: Vector3 = pts[i]
			return _tone(STONE, lerpf(0.68, 1.06, clampf(p.y / 0.75, 0, 1))))
		_tri(st, v, v.map(func(q): return (Vector2(q.z, q.y) if ax == 0 else (Vector2(q.x, q.z) if ax == 1 else Vector2(q.x, q.y))) * 0.6), cols, out, n)
	moss = 0.0
	rng.seed = 12
	_scene("rock", Node3D.new(), [_mi("Mesh", _mesh("rock", [[st, "painted"]]))])


func _stone(st: SurfaceTool, at: Vector3, size: Vector3, yaw := 0.0, tilt := 0.05) -> void:
	var b := Basis(Vector3.UP, yaw) * Basis.from_euler(Vector3(rng.randf_range(-tilt, tilt), rng.randf_range(-tilt, tilt), rng.randf_range(-tilt, tilt)))
	var c := _vary(STONE, 0.13).lerp(Color(0.60, 0.53, 0.42), rng.randf() * 0.35)
	_block(st, Transform3D(b, at), size * Vector3(1.13, 1.10, 1.05), c, 0.13, 0.22, 0.62, 1.04, 0.42)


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
				_stone(st, Vector3(x + w / 2, y + h / 2, side * depth * 0.25), Vector3(w * 1.02, h * 1.06, depth * rng.randf_range(0.50, 0.58)))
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
		moss = 0.85 if side < 0 else 0.55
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
			line.append([p, n, _tone(_vary(Color(0.47, 0.39, 0.25), 0.06), 0.62 if absf(r[0]) > 0.6 else 1.05), Vector2(x * 0.45, r[0] * 0.45)])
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

func _study_axe() -> void:
	# grip at the origin, handle +Y, edge -Z, like axe.tscn in the first set
	var st := _st()
	kind = 0.0
	var pts := [Vector3(0, -0.16, 0.012), Vector3(0.003, -0.05, 0.0), Vector3(-0.004, 0.10, -0.012), Vector3(0.004, 0.24, -0.008), Vector3(0.0, 0.38, 0.006), Vector3(0.0, 0.50, 0.002), Vector3(0.0, 0.625, 0.0)]
	_tube(st, pts, [0.027, 0.0205, 0.0195, 0.0225, 0.0195, 0.021, 0.022], 9, Color(0.46, 0.385, 0.29), Color(0.70, 0.56, 0.38), Color(0.70, 0.56, 0.38))
	kind = 1.0
	# z, bottom, top, half thickness, brightness
	var y0 := 0.545
	var sl := [[0.046, -0.036, 0.034, 0.028, 0.95], [0.030, -0.045, 0.041, 0.034, 1.05], [-0.032, -0.043, 0.037, 0.031, 1.0], [-0.062, -0.040, 0.030, 0.020, 0.85],
		[-0.110, -0.063, 0.036, 0.0145, 0.95], [-0.150, -0.093, 0.045, 0.0095, 1.1], [-0.172, -0.103, 0.052, 0.006, 1.9], [-0.188, -0.098, 0.047, 0.001, 2.2]]
	for i in sl.size() - 1:
		var a: Array = sl[i]
		var b: Array = sl[i + 1]
		var ca := _tone(ROUGH_IRON, a[4] if i != 5 else 1.1)
		var cb := _tone(ROUGH_IRON, b[4] if i != 5 else 1.35)
		if i == 6:
			ca = _tone(ROUGH_IRON, 1.8)
		var ch := 0.72
		for sx: float in [-1.0, 1.0]:
			# side with softly chamfered top and bottom
			var pa := [[0.0, a[1]], [a[3] * sx, a[1] + 0.012], [a[3] * sx, a[2] - 0.012], [0.0, a[2]]]
			var pb := [[0.0, b[1]], [b[3] * sx, b[1] + 0.012], [b[3] * sx, b[2] - 0.012], [0.0, b[2]]]
			var nv := [Vector3(sx * 0.5, -1, 0), Vector3(sx, 0, 0), Vector3(sx * 0.5, 1, 0)]
			for r in 3:
				var q := [Vector3(pa[r][0], y0 + pa[r][1], a[0]), Vector3(pb[r][0], y0 + pb[r][1], b[0]), Vector3(pb[r + 1][0], y0 + pb[r + 1][1], b[0]), Vector3(pa[r + 1][0], y0 + pa[r + 1][1], a[0])]
				var e := 1.0 if r == 1 else 1.25
				_quad(st, q, q.map(func(p): return Vector2(p.z, p.y) * 2.6), [_tone(ca, e), _tone(cb, e), _tone(cb, e), _tone(ca, e)], nv[r])
	var s: Array = sl[0]
	_block(st, Transform3D(Basis.IDENTITY, Vector3(0, y0 - 0.001, 0.045)), Vector3(0.058, 0.066, 0.012), ROUGH_IRON, 0.05, 0.3, 0.9, 1.3)
	# hide strips tied crosswise, holding the loose head; a wrapped grip
	kind = 0.0
	for spec in [[0.470, 0.505, 3, 0.0245], [-0.10, 0.03, 8, 0.0225]]:
		for i in spec[2]:
			var y := lerpf(spec[0], spec[1], float(i) / (spec[2] - 1))
			var ring: Array = []
			for k in 9:
				var a := TAU * k / 8.0
				ring.append(Vector3(cos(a) * (spec[3] + 0.003), y + sin(a + i) * 0.004, sin(a) * (spec[3] + 0.003)))
			var rr: Array = []
			rr.resize(9)
			rr.fill(0.0072)
			_tube(st, ring, rr, 4, _vary(HIDE, 0.15))
	for sx: float in [-1.0, 1.0]:
		_tube(st, [Vector3(0.022 * sx, 0.485, 0.022), Vector3(0.036 * sx, 0.545, 0.0), Vector3(0.020 * sx, 0.60, -0.014)], [0.0065, 0.0065, 0.0065], 4, HIDE)
		_tube(st, [Vector3(0.022 * sx, 0.485, -0.022), Vector3(0.0365 * sx, 0.545, 0.0), Vector3(0.020 * sx, 0.60, 0.016)], [0.0065, 0.0065, 0.0065], 4, _tone(HIDE, 0.85))
	_tube(st, [Vector3(0.02, 0.475, 0.02), Vector3(0.045, 0.43, 0.03), Vector3(0.04, 0.385, 0.032)], [0.006, 0.005, 0.003], 4, HIDE)
	_scene("axe_crude", Node3D.new(), [_mi("Mesh", _mesh("axe_crude", [[st, "painted"]]))])
	# chopping block, only so the axe has somewhere to be
	var b := _st()
	kind = 3.0
	moss = 0.4
	_tube(b, [Vector3(0, -0.1, 0), Vector3(0, 0.25, 0), Vector3(0.01, 0.47, 0), Vector3(0.01, 0.50, 0)], [0.31, 0.275, 0.27, 0.25], 18, Color(0.44, 0.385, 0.315), null, Color(0.62, 0.52, 0.38), 0.2, 0.7)
	moss = 0.0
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
	# grass clump: 5 bent blades, 3 triangles each
	var t := _st()
	for i in 5:
		var ang := TAU * i / 5.0 + rng.randf_range(-0.5, 0.5)
		var d := Vector3(cos(ang), 0, sin(ang))
		var side := d.cross(Vector3.UP).normalized() * rng.randf_range(0.013, 0.02)
		var h := rng.randf_range(0.14, 0.27)
		var p0 := d * 0.03
		var p1 := d * 0.06 + Vector3.UP * h * 0.6
		var p2 := d * rng.randf_range(0.12, 0.19) + Vector3.UP * h
		var w := [Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]
		_quad(t, [p0 - side, p0 + side, p1 + side * 0.8, p1 - side * 0.8], [Vector2(0, 0), Vector2(1, 0), Vector2(1, 0.6), Vector2(0, 0.6)], w, d)
		_tri(t, [p1 - side * 0.8, p1 + side * 0.8, p2], [Vector2(0, 0.6), Vector2(1, 0.6), Vector2(0.5, 1)], w, d)
	var tuft := _mesh("grass_clump", [[t, "grass"]])
	var places: Array = []
	var guard := 0
	while places.size() < 5200 and guard < 60000:
		guard += 1
		var r := 19.0 * sqrt(rng.randf())
		var an := rng.randf() * TAU
		var x := cos(an) * r
		var z := sin(an) * r + 3.0
		if absf(x) < HX + 0.25 and absf(z) < HZ + 0.25:
			continue
		var patchy := hn.get_noise_2d(x * 9.0, z * 9.0) * 0.5 + 0.5
		if rng.randf() > patchy * 1.25 or _path(x, z) > rng.randf_range(0.25, 0.5):
			continue
		places.append([Vector3(x, _gy(x, z) - 0.01, z), lerpf(0.6, 1.45, patchy) * rng.randf_range(0.75, 1.15)])
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = tuft
	mm.instance_count = places.size()
	for i in places.size():
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * places[i][1]), places[i][0]))
	_save(mm, "meshes/grass_field.res")
	counts["grass field (%d clumps)" % places.size()] = places.size() * counts["grass_clump"]
	var gr := MultiMeshInstance3D.new()
	gr.name = "Grass"
	gr.multimesh = mm
	gr.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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
	_scene("ground_study", Node3D.new(), [land, gr, fw, _mi("OldStones", _mesh("old_stones", [[o, "painted"]]))])


	var sky := Sky.new()
	sky.sky_material = mat["sky"]
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 0.62
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.tonemap_white = 1.8
	e.fog_enabled = true
	e.fog_light_color = Color(0.74, 0.77, 0.75)
	e.fog_density = 0.0038
	e.fog_sky_affect = 0.0
	_save(e, "materials/heartland_light.tres")
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-33, -52, 0)
	sun.light_color = Color(1.0, 0.915, 0.78)
	sun.light_energy = 1.75
	sun.shadow_enabled = true
	sun.shadow_blur = 1.4
	sun.shadow_normal_bias = 3.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 40.0
	var we := WorldEnvironment.new()
	we.name = "Environment"
	we.environment = e
	_scene("light", Node3D.new(), [sun, we])
