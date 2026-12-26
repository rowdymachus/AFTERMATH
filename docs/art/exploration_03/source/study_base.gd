extends SceneTree
## Rebuilds every file in assets/world/ (textures, materials, meshes, scenes) from code.
## The game never runs this. To change the art, edit numbers here and run, from a COPY of
## the project:  Godot --path <copy> --script res://assets/world/source/build_world_art.gd
## Needs a real window (not --headless). Shaders are hand-written and not touched.

const OUT := "res://study/"
const WOOD := Color(0.64, 0.47, 0.30)
const WOOD_DARK := Color(0.42, 0.29, 0.18)
const WOOD_CUT := Color(0.86, 0.69, 0.45)
const BARK := Color(0.47, 0.37, 0.28)
const IRON := Color(0.40, 0.41, 0.43)
const STEEL := Color(0.80, 0.82, 0.84)
const LEAF := Color(0.475, 0.555, 0.325)

var rng := RandomNumberGenerator.new()
var tex := {}
var mat := {}
var counts := {}


var kind := 0.0
var moss := 0.0


func _first_set() -> void:
	for d in ["meshes", "materials", "textures"]:
		DirAccess.make_dir_recursive_absolute(OUT + d)
	rng.seed = 7
	_textures()
	_materials()
	_oak()
	_stump()
	_axe()
	_rack()
	_bench()
	_wall()
	_rocks()
	_bushes()
	_ground()
	_backdrop()
	_daylight()
	_dressing()
	for k in counts:
		print("[tris] %s = %d" % [k, counts[k]])
	print("[build] done")
	quit()


# ------------------------------------------------------------------ saving

func _save(r: Resource, path: String) -> Resource:
	r.take_over_path(OUT + path)   # so other files point to this one instead of copying it
	var e := ResourceSaver.save(r, OUT + path)
	if e != OK:
		push_error("save %s: %s" % [path, error_string(e)])
	return r


func _mesh(name: String, surfaces: Array) -> ArrayMesh:
	var m := ArrayMesh.new()
	var tris := 0
	for s in surfaces:
		var st: SurfaceTool = s[0]
		st.index()
		st.optimize_indices_for_cache()
		st.commit(m)
		m.surface_set_material(m.get_surface_count() - 1, mat[s[1]])
		tris += m.surface_get_array_index_len(m.get_surface_count() - 1) / 3
	counts[name] = tris
	return _save(m, "meshes/%s.res" % name)


func _mi(name: String, m: Mesh) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.name = name
	n.mesh = m
	return n


func _scene(name: String, root: Node, children: Array) -> void:
	root.name = name.to_pascal_case()
	for c in children:
		root.add_child(c)
		c.owner = root
	var p := PackedScene.new()
	p.pack(root)
	_save(p, name + ".tscn")
	root.free()


func _inst(name: String, node_name: String, t: Transform3D) -> Node3D:
	var n: Node3D = load(OUT + name + ".tscn").instantiate()
	n.name = node_name
	n.transform = t
	return n


# ------------------------------------------------------------------ geometry helpers

func _st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


## One triangle; `out` tells which side is the outside. n = 3 normals, or empty for flat.
func _tri(st: SurfaceTool, v: Array, uv: Array, col: Array, out: Vector3, n: Array = [], uv2 := Vector2(-1, 0)) -> void:
	var g: Vector3 = (v[1] - v[0]).cross(v[2] - v[0])
	var order := [0, 1, 2]
	var flat := g.normalized()
	if g.dot(out) > 0.0:
		order = [0, 2, 1]
	else:
		flat = -flat
	for i in order:
		st.set_color(Color(col[i].r, col[i].g, col[i].b, 1.0 - moss))
		st.set_uv(uv[i])
		if true:
			st.set_uv2(uv2 if uv2.x >= 0.0 else Vector2(0, kind))
		st.set_normal(n[i] if not n.is_empty() else flat)
		st.add_vertex(v[i])


func _quad(st: SurfaceTool, v: Array, uv: Array, col: Array, out: Vector3, n: Array = [], uv2 := Vector2(-1, 0)) -> void:
	for t in [[0, 1, 2], [0, 2, 3]]:
		_tri(st, [v[t[0]], v[t[1]], v[t[2]]], [uv[t[0]], uv[t[1]], uv[t[2]]],
			[col[t[0]], col[t[1]], col[t[2]]], out,
			[] if n.is_empty() else [n[t[0]], n[t[1]], n[t[2]]], uv2)


func _vary(c: Color, amount := 0.08) -> Color:
	var k := 1.0 + rng.randf_range(-amount, amount)
	return Color(c.r * k, c.g * k * rng.randf_range(0.98, 1.02), c.b * k)


## Sawn timber centred on t: X wide, Y long (grain), Z thick. bevel 0 = plain box (12 tris),
## otherwise the long edges are cut (28 tris). dark_low darkens the bottom end.
func _plank(st: SurfaceTool, t: Transform3D, size: Vector3, c: Color, bevel := 0.012, dark_low := 1.0) -> void:
	var h := size / 2.0
	var ring: Array[Vector2] = [Vector2(-h.x, -h.z), Vector2(h.x, -h.z), Vector2(h.x, h.z), Vector2(-h.x, h.z)]
	if bevel > 0.0:
		var b := minf(bevel, minf(h.x, h.z) * 0.6)
		ring = [Vector2(-h.x + b, -h.z), Vector2(h.x - b, -h.z), Vector2(h.x, -h.z + b), Vector2(h.x, h.z - b),
			Vector2(h.x - b, h.z), Vector2(-h.x + b, h.z), Vector2(-h.x, h.z - b), Vector2(-h.x, -h.z + b)]
	var off := Vector2(rng.randf(), rng.randf())
	var low := Color(c.r * dark_low, c.g * dark_low, c.b * dark_low)
	var u := 0.0
	for i in ring.size():
		var a := ring[i]
		var b2 := ring[(i + 1) % ring.size()]
		var u2 := u + a.distance_to(b2) * 2.0
		var mid := (a + b2) / 2.0
		var edge := (b2 - a).orthogonal()
		if edge.dot(mid) < 0.0:
			edge = -edge
		_quad(st, [t * Vector3(a.x, -h.y, a.y), t * Vector3(b2.x, -h.y, b2.y), t * Vector3(b2.x, h.y, b2.y), t * Vector3(a.x, h.y, a.y)],
			[Vector2(u, 0) + off, Vector2(u2, 0) + off, Vector2(u2, size.y * 0.7) + off, Vector2(u, size.y * 0.7) + off],
			[low, low, c, c], t.basis * Vector3(edge.x, 0, edge.y))
		u = u2
	for s in [-1.0, 1.0]:
		var cc := (c if s > 0 else low).lerp(WOOD_CUT, 0.25)
		for i in range(1, ring.size() - 1):
			var p := [ring[0], ring[i], ring[i + 1]]
			_tri(st, p.map(func(q): return t * Vector3(q.x, h.y * s, q.y)),
				p.map(func(q): return Vector2(q.x, q.y * 0.15) + off), [cc, cc, cc], t.basis * Vector3(0, s, 0))


## Round tube through points. cap_a / cap_b: Color to close that end, or null.
func _tube(st: SurfaceTool, pts: Array, radii: Array, sides: int, c: Color, cap_a: Variant = null, cap_b: Variant = null,
		flare := 0.0, dark_low := 1.0) -> void:
	var rings: Array = []
	var norms: Array = []
	var ref := Vector3(1, 0, 0) if absf((pts[-1] - pts[0]).normalized().x) < 0.8 else Vector3(0, 0, 1)
	var length := 0.0
	var vs: Array = []
	for i in pts.size():
		var dir: Vector3 = (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		var x := ref.slide(dir).normalized()
		var z := x.cross(dir)
		if i > 0:
			length += pts[i].distance_to(pts[i - 1])
		vs.append(length)
		var ring: Array = []
		var nr: Array = []
		for s in sides + 1:
			var a := TAU * s / sides
			var d := x * cos(a) + z * sin(a)
			var r: float = radii[i]
			if flare > 0.0:
				r *= 1.0 + flare * maxf(0.0, 1.0 - length / 0.7) * (0.5 + 0.5 * cos(a * 4.0))
			ring.append(pts[i] + d * r)
			nr.append(d)
		rings.append(ring)
		norms.append(nr)
	var around := maxf(1.0, roundf(radii[0] * TAU * 1.2))
	for i in pts.size() - 1:
		var ca := c * lerpf(dark_low, 1.0, clampf(float(i) / (pts.size() - 1) * 2.0, 0, 1))
		var cb := c * lerpf(dark_low, 1.0, clampf(float(i + 1) / (pts.size() - 1) * 2.0, 0, 1))
		for s in sides:
			var u0 := around * s / sides
			var u1 := around * (s + 1) / sides
			_quad(st, [rings[i][s], rings[i][s + 1], rings[i + 1][s + 1], rings[i + 1][s]],
				[Vector2(u0, vs[i]), Vector2(u1, vs[i]), Vector2(u1, vs[i + 1]), Vector2(u0, vs[i + 1])],
				[ca, ca, cb, cb], norms[i][s] + norms[i][s + 1], [norms[i][s], norms[i][s + 1], norms[i + 1][s + 1], norms[i + 1][s]])
	for e in [[cap_a, 0, 1], [cap_b, pts.size() - 1, pts.size() - 2]]:
		if e[0] != null:
			for s in sides:
				_tri(st, [pts[e[1]], rings[e[1]][s], rings[e[1]][s + 1]], [Vector2(0.5, 0.5), Vector2(0.5, 0.52), Vector2(0.52, 0.5)],
					[e[0], Color(e[0]).darkened(0.1), Color(e[0]).darkened(0.1)], pts[e[1]] - pts[e[2]])


## Ball made of triangles: returns [points, faces]. 0 = 20, 1 = 80, 2 = 320 triangles.
func _ico(sub: int) -> Array:
	var g := (1.0 + sqrt(5.0)) / 2.0
	var v: Array = []
	for p in [Vector3(-1, g, 0), Vector3(1, g, 0), Vector3(-1, -g, 0), Vector3(1, -g, 0), Vector3(0, -1, g), Vector3(0, 1, g),
			Vector3(0, -1, -g), Vector3(0, 1, -g), Vector3(g, 0, -1), Vector3(g, 0, 1), Vector3(-g, 0, -1), Vector3(-g, 0, 1)]:
		v.append(p.normalized())
	var f: Array = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
		[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
	for _i in sub:
		var cache := {}
		var nf: Array = []
		var mid := func(a: int, b: int) -> int:
			var k := Vector2i(mini(a, b), maxi(a, b))
			if not cache.has(k):
				v.append(((v[a] + v[b]) / 2.0).normalized())
				cache[k] = v.size() - 1
			return cache[k]
		for t in f:
			var a: int = mid.call(t[0], t[1])
			var b: int = mid.call(t[1], t[2])
			var c: int = mid.call(t[2], t[0])
			nf.append_array([[t[0], a, c], [t[1], b, a], [t[2], c, b], [a, b, c]])
		f = nf
	return [v, f]


# ------------------------------------------------------------------ foliage

func _leaf_shade(p: Vector3, n: Vector3, lo: float, hi: float) -> Color:
	var up := clampf(inverse_lerp(lo, hi, p.y), 0, 1)
	var k := lerpf(0.72, 1.10, up) * lerpf(0.58, 1.16, smoothstep(-0.7, 0.8, n.y))
	return Color(LEAF.r * k * lerpf(0.92, 1.05, up), LEAF.g * k, LEAF.b * k)


## Soft bumps, so a clump of leaves is never a perfect ball.
func _lobe(d: Vector3, c: Vector3) -> float:
	return 1.0 + 0.11 * sin(d.x * 4.3 + c.x * 5.0) * cos(d.z * 3.9 + c.z * 4.0) + 0.07 * sin(d.y * 5.0 + d.x * 3.0 + c.y * 3.0)


## clumps: [centre, radius, squash]. cards: leaf pictures per square metre of ball.
func _foliage(st: SurfaceTool, clumps: Array, cards: float, card_size: float, sub := 1, wind := 1.0) -> void:
	var lo := INF
	var hi := -INF
	var middle := Vector3.ZERO
	for c in clumps:
		lo = minf(lo, c[0].y - c[1] * c[2])
		hi = maxf(hi, c[0].y + c[1] * c[2])
		middle += c[0] / clumps.size()
	var ico := _ico(sub)
	for c in clumps:
		var pts: Array = []
		var ns: Array = []
		for p in ico[0]:
			var r: float = c[1] * (0.80 if cards > 0.0 else 1.0) * rng.randf_range(0.95, 1.03) * _lobe(p, c[0])
			pts.append(c[0] + Vector3(p.x, p.y * c[2], p.z) * r)
			ns.append(p)
		for f in ico[1]:
			var v: Array = f.map(func(i): return pts[i])
			var n: Array = f.map(func(i): return ns[i])
			var flat: Vector3 = n[0] + n[1] + n[2]
			var ax := flat.abs().max_axis_index()
			var uv: Array = v.map(func(q): return Vector2(q.y, q.z) * 0.8 if ax == 0 else (Vector2(q.x, q.z) * 0.8 if ax == 1 else Vector2(q.x, q.y) * 0.8))
			var shade := 0.72 if cards > 0.0 else 0.92
			_tri(st, v, uv, [0, 1, 2].map(func(i): return _leaf_shade(v[i], n[i], lo, hi) * shade), flat, n, Vector2(1, wind * 0.6))
		var count := int(cards * 4.0 * PI * c[1] * c[1] * c[2])
		for i in count:
			# even spread over the ball
			var y := 1.0 - 2.0 * (i + 0.5) / count
			var a := i * 2.39996 + rng.randf_range(-0.3, 0.3)
			var d := Vector3(cos(a) * sqrt(1 - y * y), y, sin(a) * sqrt(1 - y * y))
			var p: Vector3 = c[0] + Vector3(d.x, d.y * c[2], d.z) * c[1] * rng.randf_range(0.80, 1.02) * _lobe(d, c[0])
			var hidden := false
			for o in clumps:
				if o != c and p.distance_to(o[0]) < o[1] * 0.8:
					hidden = true
			if hidden:
				continue
			var face := (d * Vector3(1, 0.6, 1) + Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.6, 1), rng.randf_range(-1, 1)) * 0.30).normalized()
			var side := face.cross(Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))).normalized()
			var up := side.cross(face)
			var s := card_size * rng.randf_range(0.8, 1.2) / 2.0
			var nn := (d * 0.6 + (p - middle).normalized() * 0.6 + Vector3.UP * 0.15).normalized()
			var col := _vary(_leaf_shade(p, d, lo, hi), 0.12)
			_quad(st, [p - side * s - up * s, p + side * s - up * s, p + side * s + up * s, p - side * s + up * s],
				[Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)], [col, col, col, col], face, [nn, nn, nn, nn], Vector2(0, wind))


# ------------------------------------------------------------------ textures and materials

func _noise(freq: float, w: int, h: int, seed_: int, oct := 4) -> Image:
	var n := FastNoiseLite.new()
	n.seed = seed_
	n.frequency = freq
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.fractal_octaves = oct
	return n.get_seamless_image(w, h)


func _tex(name: String, img: Image) -> void:
	img.generate_mipmaps()
	tex[name] = _save(ImageTexture.create_from_image(img), "textures/%s.res" % name)


func _textures() -> void:
	_tex("noise", _noise(0.012, 256, 256, 3, 5))
	# grain and bark: noise squeezed along the trunk so it forms long streaks
	for spec in [["wood", 0.09, 8, 0.72, 1.06], ["bark", 0.05, 40, 0.45, 1.15]]:
		var a := _noise(spec[1], 256, spec[2] * 4, 11, 3)
		a.resize(256, 256, Image.INTERPOLATE_CUBIC)
		var b := _noise(0.2, 256, 32, 23, 2)
		b.resize(256, 256, Image.INTERPOLATE_CUBIC)
		var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
		for y in 256:
			for x in 256:
				var v := a.get_pixel(x, y).r
				if spec[0] == "bark":
					v = clampf(absf(v - 0.5) * 3.2, 0, 1)
				v = lerpf(v, b.get_pixel(x, y).r, 0.35)
				var k := clampf(lerpf(spec[3], spec[4], v), 0, 1)
				img.set_pixel(x, y, Color(k, k, k))
		_tex(spec[0], img)
	# a spray of small leaves on a clear background
	var leaf := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	leaf.fill(Color(0.50, 0.55, 0.42, 0.0))
	for i in 40:
		var f := sqrt((i + 0.5) / 40.0)
		var a := i * 2.39996
		var c := Vector2(128, 128) + Vector2(cos(a), sin(a)) * f * 98.0
		var d := Vector2(cos(a + rng.randf_range(-0.9, 0.9)), sin(a + rng.randf_range(-0.9, 0.9))).normalized()
		var l := rng.randf_range(23, 34)
		var w := l * 0.5
		var shade := rng.randf_range(0.62, 1.0)
		for y in range(maxi(0, int(c.y - l)), mini(256, int(c.y + l) + 1)):
			for x in range(maxi(0, int(c.x - l)), mini(256, int(c.x + l) + 1)):
				var q := Vector2(x, y) - c
				var u := q.dot(d) / l
				var v := q.dot(d.orthogonal()) / w
				# wavy oak-like edge
				var edge := sqrt(maxf(0, 1 - u * u)) * (0.82 + 0.18 * cos(u * 12.0))
				if absf(u) < 1.0 and absf(v) < edge:
					var k := shade * (0.86 if absf(v) < 0.1 else (1.0 if v > 0 else 0.92))
					leaf.set_pixel(x, y, Color(k, k, k * 0.92, 1))
	_tex("leaves", leaf)


func _std(name: String, t: String, rough: float, metal := 0.0) -> void:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.roughness = rough
	m.metallic = metal
	if t != "":
		m.albedo_texture = tex[t]
	mat[name] = _save(m, "materials/%s.tres" % name)


func _shader(name: String, params: Dictionary) -> void:
	var m := ShaderMaterial.new()
	m.shader = load(OUT + "shaders/%s.gdshader" % name)
	for k in params:
		m.set_shader_parameter(k, params[k])
	mat[name] = _save(m, "materials/%s.tres" % name)


func _materials() -> void:
	_std("wood", "wood", 0.85)
	_std("bark", "bark", 0.95)
	_std("metal", "", 0.45, 0.55)
	_std("stone", "noise", 0.95)
	# trodden earth at the oak, saw bench, rack (HeartlandLayout) and the start point
	var worn := PackedVector4Array([Vector4(6, 0, 1.5, 0), Vector4(0, 6, 2.3, 0), Vector4(-6, 0, 1.9, 0), Vector4(0, -2, 1.5, 0)])
	_shader("ground", {"noise_tex": tex["noise"], "worn": worn})
	_shader("grass", {"noise_tex": tex["noise"], "worn": worn})
	_shader("foliage", {"leaf_tex": tex["leaves"]})
	_shader("sky", {"noise_tex": tex["noise"]})


# ------------------------------------------------------------------ objects

func _oak() -> void:
	var t := _st()
	_tube(t, [Vector3(0, -0.1, 0), Vector3(0.0, 0.25, 0), Vector3(0.02, 0.8, 0.01), Vector3(0.05, 1.7, 0.03), Vector3(0.0, 2.7, 0.06), Vector3(-0.05, 3.9, 0)],
		[0.42, 0.37, 0.31, 0.27, 0.25, 0.14], 12, BARK, null, null, 0.45, 0.75)
	var clumps := [
		[Vector3(0.0, 5.35, 0.0), 1.65, 0.85],
		[Vector3(1.55, 4.2, 0.35), 1.2, 0.8],
		[Vector3(0.2, 4.0, 1.55), 1.15, 0.8],
		[Vector3(-1.5, 4.35, 0.55), 1.25, 0.82],
		[Vector3(-0.75, 4.1, -1.4), 1.2, 0.8],
		[Vector3(0.95, 4.5, -1.2), 1.15, 0.82],
	]
	var from := [2.0, 2.5, 2.3, 2.7, 2.6]
	for i in 5:
		var end: Vector3 = clumps[i + 1][0] + Vector3(0, -0.45, 0)
		var a := Vector3(0.02, from[i], 0.04)
		_tube(t, [a, a.lerp(end, 0.5) + Vector3(0, -0.12, 0), end], [0.14, 0.10, 0.05], 6, BARK * 0.92)
	var f := _st()
	_foliage(f, clumps, 3.6, 1.0)
	_scene("oak_tree", Node3D.new(), [_mi("Mesh", _mesh("oak_tree", [[t, "bark"], [f, "foliage"]]))])
	# cheap copy for the far hills only
	var ft := _st()
	_tube(ft, [Vector3(0, -0.5, 0), Vector3(0, 3.6, 0)], [0.4, 0.22], 5, BARK * 0.8)
	var ff := _st()
	_foliage(ff, [[Vector3(0, 5.2, 0), 1.9, 0.85], [Vector3(1.3, 4.2, 0.5), 1.5, 0.8], [Vector3(-1.3, 4.3, -0.3), 1.6, 0.8]], 0.0, 0.0, 1, 0.0)
	_mesh("oak_far", [[ft, "bark"], [ff, "foliage"]])


func _stump() -> void:
	var t := _st()
	_tube(t, [Vector3(0, -0.1, 0), Vector3(0, 0.2, 0), Vector3(0.01, 0.42, 0)], [0.42, 0.37, 0.34], 12, BARK, null, WOOD_CUT, 0.45, 0.75)
	_scene("oak_stump", Node3D.new(), [_mi("Mesh", _mesh("oak_stump", [[t, "bark"]]))])


func _axe() -> void:
	# origin = where the hand holds it, handle along +Y, cutting edge towards -Z
	var w := _st()
	var pts: Array = []
	var rad: Array = []
	for i in 6:
		var k := i / 5.0
		pts.append(Vector3(0, lerpf(-0.14, 0.60, k), 0.018 * sin(k * PI * 1.4)))
		rad.append(lerpf(0.0175, 0.0145, k) + (0.005 if i == 0 else 0.0))
	_tube(w, pts, rad, 8, WOOD * 1.12, WOOD_CUT, WOOD_CUT)
	var m := _st()
	# slices from the back of the head to the edge: z, bottom, top, half thickness, colour
	var y0 := 0.535
	var sl := [[0.036, -0.036, 0.036, 0.021, IRON], [-0.030, -0.040, 0.036, 0.022, IRON], [-0.075, -0.040, 0.032, 0.012, IRON],
		[-0.135, -0.085, 0.046, 0.007, IRON.lightened(0.12)], [-0.165, -0.112, 0.058, 0.0045, STEEL], [-0.185, -0.120, 0.064, 0.0006, STEEL]]
	for i in sl.size() - 1:
		var a: Array = sl[i]
		var b: Array = sl[i + 1]
		var ca: Color = a[4] if i < 4 else STEEL
		var cb: Color = b[4]
		for q in [[1, 1, Vector3(1, 0, 0)], [-1, -1, Vector3(-1, 0, 0)]]:
			_quad(m, [Vector3(a[3] * q[0], y0 + a[1], a[0]), Vector3(a[3] * q[0], y0 + a[2], a[0]), Vector3(b[3] * q[0], y0 + b[2], b[0]), Vector3(b[3] * q[0], y0 + b[1], b[0])],
				[Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], [ca, ca, cb, cb], q[2])
		for q in [[2, Vector3.UP], [1, Vector3.DOWN]]:
			_quad(m, [Vector3(-a[3], y0 + a[q[0]], a[0]), Vector3(a[3], y0 + a[q[0]], a[0]), Vector3(b[3], y0 + b[q[0]], b[0]), Vector3(-b[3], y0 + b[q[0]], b[0])],
				[Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], [ca, ca, cb, cb], q[1])
	var s: Array = sl[0]
	_quad(m, [Vector3(-s[3], y0 + s[1], s[0]), Vector3(s[3], y0 + s[1], s[0]), Vector3(s[3], y0 + s[2], s[0]), Vector3(-s[3], y0 + s[2], s[0])],
		[Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], [IRON, IRON, IRON, IRON], Vector3.BACK)
	_scene("axe", Node3D.new(), [_mi("Mesh", _mesh("axe", [[w, "wood"], [m, "metal"]]))])


## Beam from a to b; w along `wide`, th the other way.
func _beam(st: SurfaceTool, a: Vector3, b: Vector3, w: float, th: float, c: Color, wide := Vector3.RIGHT, bevel := 0.012, dark := 1.0) -> void:
	var y := (b - a).normalized()
	var x := wide.slide(y).normalized()
	_plank(st, Transform3D(Basis(x, y, x.cross(y)), (a + b) / 2.0), Vector3(w, a.distance_to(b), th), c, bevel, dark)


func _rack() -> void:
	# fits the 1.2 x 1.6 x 0.4 box, front = -Z and +Z alike
	var w := _st()
	for x in [-0.53, 0.53]:
		_beam(w, Vector3(x, 0, 0), Vector3(x, 1.52, 0), 0.10, 0.10, _vary(WOOD_DARK * 1.15), Vector3.RIGHT, 0.014, 0.7)
		_beam(w, Vector3(x, 0.05, -0.2), Vector3(x, 0.05, 0.2), 0.11, 0.10, _vary(WOOD_DARK))
		for z in [-1.0, 1.0]:
			_beam(w, Vector3(x, 0.08, 0.17 * z), Vector3(x, 0.36, 0.03 * z), 0.06, 0.05, _vary(WOOD_DARK))
	_beam(w, Vector3(-0.6, 0.38, 0), Vector3(0.6, 0.38, 0), 0.09, 0.05, _vary(WOOD), Vector3.UP)
	for z in [-1.0, 1.0]:
		# two rails with a slot between them: the axe heads rest on top
		_beam(w, Vector3(-0.59, 1.14, 0.068 * z), Vector3(0.59, 1.14, 0.068 * z), 0.10, 0.035, _vary(WOOD), Vector3.UP)
		# little roof
		_beam(w, Vector3(-0.6, 1.535, 0.098 * z), Vector3(0.6, 1.535, 0.098 * z), 0.22, 0.028, _vary(WOOD_DARK * 1.3), Vector3(0, -0.42 * z, 1).normalized())
	var kids := [_mi("Mesh", _mesh("axe_rack", [[w, "wood"]]))]
	var i := 0
	for x in [-0.31, 0.0, 0.31]:
		i += 1
		var b := Basis(Vector3.UP, -PI / 2.0)
		kids.append(_inst("axe", "Axe%d" % i, Transform3D(b, Vector3(x - 0.06, 0.775, 0))))
	_scene("axe_rack", Node3D.new(), kids)


func _bench() -> void:
	# fits the 1.6 x 0.9 x 0.6 box (only the bow saw's frame stands above it)
	var w := _st()
	for z in [-0.115, 0.115]:
		_beam(w, Vector3(-0.8, 0.53, z), Vector3(0.8, 0.53, z), 0.22, 0.06, _vary(WOOD), Vector3.BACK, 0.014)
	for x in [-0.6, 0.6]:
		for z in [-1.0, 1.0]:
			_beam(w, Vector3(x * 1.12, 0, 0.27 * z), Vector3(x, 0.51, 0.12 * z), 0.08, 0.08, _vary(WOOD_DARK * 1.1), Vector3.RIGHT, 0.012, 0.7)
		_beam(w, Vector3(x * 1.06, 0.24, -0.23), Vector3(x * 1.06, 0.24, 0.23), 0.07, 0.04, _vary(WOOD_DARK), Vector3.UP)
		# cradle that holds the log
		for z in [-1.0, 1.0]:
			_beam(w, Vector3(x * 0.72, 0.55, 0.06 * z), Vector3(x * 0.72, 0.78, 0.19 * z), 0.07, 0.05, _vary(WOOD_DARK * 1.2))
	_beam(w, Vector3(-0.64, 0.24, 0), Vector3(0.64, 0.24, 0), 0.07, 0.05, _vary(WOOD_DARK), Vector3.UP)
	# bow saw frame, blade across the log
	var sx := 0.12
	for z in [-0.29, 0.29]:
		_beam(w, Vector3(sx, 0.76, z), Vector3(sx, 1.12, z * 0.93), 0.035, 0.03, _vary(WOOD * 1.1), Vector3.BACK, 0.006)
	_beam(w, Vector3(sx, 0.95, -0.28), Vector3(sx, 0.95, 0.28), 0.03, 0.022, _vary(WOOD * 1.1), Vector3.UP, 0.005)
	_beam(w, Vector3(sx, 1.095, -0.27), Vector3(sx, 1.095, 0.27), 0.012, 0.012, WOOD_CUT, Vector3.UP, 0.0)
	var b := _st()
	_tube(b, [Vector3(-0.72, 0.725, 0), Vector3(0, 0.73, 0.005), Vector3(0.70, 0.725, 0)], [0.125, 0.12, 0.115], 12, BARK, WOOD_CUT, WOOD_CUT)
	var m := _st()
	_plank(m, Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(sx, 0.79, 0)), Vector3(0.004, 0.58, 0.045), STEEL, 0.0)
	_scene("saw_bench", Node3D.new(), [_mi("Mesh", _mesh("saw_bench", [[w, "wood"], [b, "bark"], [m, "metal"]]))])


func _wall() -> void:
	# 2.0 wide (X) x 2.4 high x 0.3 thick (Z), origin at the middle of the bottom edge
	var w := _st()
	_plank(w, Transform3D(Basis.IDENTITY, Vector3(0, 1.12, 0)), Vector3(1.98, 2.24, 0.02), WOOD_DARK * 0.45, 0.0)
	var n := 8
	for i in n:
		var pw := 1.98 / n
		var h := rng.randf_range(2.27, 2.38)
		_plank(w, Transform3D(Basis(Vector3.BACK, rng.randf_range(-0.004, 0.004)), Vector3(-0.99 + pw * (i + 0.5), h / 2.0, rng.randf_range(-0.012, 0.012))),
			Vector3(pw - 0.008, h, 0.10), _vary(WOOD, 0.13), 0.014, 0.62)
	for x in [-0.915, 0.915]:
		_plank(w, Transform3D(Basis.IDENTITY, Vector3(x, 1.2, 0)), Vector3(0.17, 2.4, 0.29), _vary(WOOD_DARK * 1.1, 0.06), 0.022, 0.65)
	for y in [0.5, 1.8]:
		for z in [-0.095, 0.095]:
			_beam(w, Vector3(-0.82, y, z), Vector3(0.82, y, z), 0.15, 0.075, _vary(WOOD_DARK * 1.25), Vector3.UP, 0.014)
	_scene("plank_wall", Node3D.new(), [_mi("Mesh", _mesh("plank_wall", [[w, "wood"]]))])


func _rocks() -> void:
	# [name, size, detail, seed]
	for spec in [["rock_large", Vector3(1.0, 0.72, 0.8), 2, 5], ["rock_medium", Vector3(0.55, 0.36, 0.45), 1, 9], ["rock_small", Vector3(0.26, 0.16, 0.21), 1, 13]]:
		rng.seed = spec[3]
		var ico := _ico(spec[2])
		var cuts: Array = []
		for i in 11:
			cuts.append([Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.2, 1), rng.randf_range(-1, 1)).normalized(), rng.randf_range(0.66, 0.88)])
		var pts: Array = ico[0].map(func(p: Vector3):
			var q := p
			for c in cuts:
				var over: float = q.dot(c[0]) - c[1]
				if over > 0.0:
					q -= c[0] * over
			q *= rng.randf_range(0.985, 1.015)
			return Vector3(q.x, maxf(q.y, -0.35), q.z) * spec[1] + Vector3(0, spec[1].y * 0.2, 0))
		var st := _st()
		for f in ico[1]:
			var v: Array = f.map(func(i): return pts[i])
			var out: Vector3 = v[0] + v[1] + v[2] - Vector3(0, spec[1].y * 0.6, 0)
			var n: Vector3 = (v[1] - v[0]).cross(v[2] - v[0]).normalized()
			if n.dot(out) < 0.0:
				n = -n
			var ax := n.abs().max_axis_index()
			if n.y < -0.7:
				continue   # never seen from above
			var c := Color(0.62, 0.61, 0.58).lerp(Color(0.52, 0.56, 0.36), smoothstep(0.75, 0.98, n.y) * 0.55)
			c = _vary(c * lerpf(0.72, 1.05, clampf(v[0].y / spec[1].y, 0, 1)), 0.04)
			_tri(st, v, v.map(func(q): return (Vector2(q.y, q.z) if ax == 0 else (Vector2(q.x, q.z) if ax == 1 else Vector2(q.x, q.y))) * 0.7), [c, c, c], out)
		_scene(spec[0], Node3D.new(), [_mi("Mesh", _mesh(spec[0], [[st, "stone"]]))])
	rng.seed = 21


func _bushes() -> void:
	for spec in [
		["bush_round", [[Vector3(0, 0.42, 0), 0.62, 0.85], [Vector3(0.5, 0.3, 0.2), 0.42, 0.85], [Vector3(-0.42, 0.28, -0.25), 0.44, 0.85]]],
		["bush_low", [[Vector3(0, 0.2, 0), 0.42, 0.75], [Vector3(0.45, 0.15, -0.1), 0.32, 0.75]]]]:
		var f := _st()
		_foliage(f, spec[1], 11.0, 0.5, 1, 0.35)
		_scene(spec[0], Node3D.new(), [_mi("Mesh", _mesh(spec[0], [[f, "foliage"]]))])


# ------------------------------------------------------------------ ground, hills, sky

func _ground() -> void:
	var p := PlaneMesh.new()
	p.size = Vector2(80, 80)
	p.material = mat["ground"]
	_save(p, "meshes/ground.res")
	counts["ground"] = 2
	var g := _mi("Mesh", p)
	g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_scene("ground", Node3D.new(), [g])
	# one tuft = 6 blades of one triangle
	var st := _st()
	for i in 6:
		var a := TAU * i / 6.0 + rng.randf_range(-0.4, 0.4)
		var d := Vector3(cos(a), 0, sin(a))
		var side := d.cross(Vector3.UP) * 0.014
		var base := d * rng.randf_range(0.01, 0.07)
		var tip := base + d * rng.randf_range(0.03, 0.10) + Vector3.UP * rng.randf_range(0.13, 0.26)
		_tri(st, [base - side, base + side, tip], [Vector2(0, 0), Vector2(1, 0), Vector2(0.5, 1)], [Color.WHITE, Color.WHITE, Color.WHITE], d)
	var tuft := _mesh("grass_tuft", [[st, "grass"]])
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = tuft
	mm.instance_count = 420
	for i in mm.instance_count:
		var s := rng.randf_range(0.6, 1.25)
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.7, 1.1), s)),
			Vector3(rng.randf_range(-5, 5), 0, rng.randf_range(-5, 5))))
	mm.custom_aabb = AABB(Vector3(-5.2, 0, -5.2), Vector3(10.4, 0.4, 10.4))
	_save(mm, "meshes/grass_patch.res")
	counts["grass_patch (10 x 10 m)"] = 420 * 6
	var n := MultiMeshInstance3D.new()
	n.name = "Tufts"
	n.multimesh = mm
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.visibility_range_end = 26.0
	_scene("grass_patch", Node3D.new(), [n])


func _hill(n: FastNoiseLite, p: Vector2) -> float:
	var out := maxf(absf(p.x), absf(p.y)) - 40.0
	var rise := smoothstep(0.0, 70.0, out)
	return rise * (3.0 + 13.0 * (n.get_noise_2dv(p) * 0.5 + 0.5) + smoothstep(60.0, 220.0, out) * 14.0) - 0.0


func _backdrop() -> void:
	# hills all around the 80 x 80 m play square, to look at, not to walk on
	var n := FastNoiseLite.new()
	n.seed = 4
	n.frequency = 0.011
	n.fractal_octaves = 2
	var steps := [40.0, 46.0, 54.0, 64.0, 76.0, 90.0, 108.0, 130.0, 160.0, 200.0, 250.0]
	var per := 14
	var at := func(ring: int, k: int) -> Vector3:
		var side := k / per % 4
		var f := float(k % per) / per * 2.0 - 1.0
		var e: Vector2 = [Vector2(f, -1), Vector2(1, f), Vector2(-f, 1), Vector2(-1, -f)][side] * steps[ring]
		return Vector3(e.x, _hill(n, e), e.y)
	var nor := func(p: Vector3) -> Vector3:
		var q := Vector2(p.x, p.z)
		return Vector3(_hill(n, q - Vector2(1, 0)) - _hill(n, q + Vector2(1, 0)), 2.0, _hill(n, q - Vector2(0, 1)) - _hill(n, q + Vector2(0, 1))).normalized()
	var st := _st()
	var w := [Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]
	var z := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
	for r in steps.size() - 1:
		for k in per * 4:
			var v := [at.call(r, k), at.call(r, k + 1), at.call(r + 1, k + 1), at.call(r + 1, k)]
			_quad(st, v, z, w, Vector3.UP, v.map(func(q): return nor.call(q)))
	var hills := _mi("Hills", _mesh("hills", [[st, "ground"]]))
	hills.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = load(OUT + "meshes/oak_far.res")
	var places: Array = []
	while places.size() < 64:
		var p := Vector2(rng.randf_range(-150, 150), rng.randf_range(-150, 150))
		var out := maxf(absf(p.x), absf(p.y))
		if out > 48.0 and n.get_noise_2dv(p * 2.3 + Vector2(500, 0)) > 0.02:   # in groves
			places.append(p)
	mm.instance_count = places.size()
	for i in places.size():
		var s := rng.randf_range(0.9, 1.6)
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * s), Vector3(places[i].x, _hill(n, places[i]), places[i].y)))
	_save(mm, "meshes/far_trees.res")
	counts["far_trees (64)"] = 64 * counts["oak_far"]
	var t := MultiMeshInstance3D.new()
	t.name = "FarTrees"
	t.multimesh = mm
	t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_scene("hills_backdrop", Node3D.new(), [hills, t])


func _daylight() -> void:
	var sky := Sky.new()
	sky.sky_material = mat["sky"]
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 0.9
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.tonemap_white = 1.6
	e.fog_enabled = true
	e.fog_light_color = Color(0.70, 0.80, 0.86)
	e.fog_density = 0.0022
	e.fog_sky_affect = 0.0
	_save(e, "materials/daylight_environment.tres")
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-42, 128, 0)
	sun.light_color = Color(1.0, 0.94, 0.82)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	sun.shadow_blur = 1.2
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 45.0
	var we := WorldEnvironment.new()
	we.name = "Environment"
	we.environment = e
	_scene("daylight", Node3D.new(), [sun, we])


func _dressing() -> void:
	# everything that is only decoration, already placed for the 80 x 80 m Heartland
	var kids: Array = [_inst("hills_backdrop", "HillsBackdrop", Transform3D.IDENTITY)]
	for x in 8:
		for z in 8:
			kids.append(_inst("grass_patch", "Grass_%d_%d" % [x, z],
				Transform3D(Basis(Vector3.UP, rng.randi_range(0, 3) * PI / 2.0), Vector3(-35 + x * 10, 0, -35 + z * 10))))
	var placed := [["rock_large", 10.5, 9.0], ["rock_medium", 11.7, 8.3], ["rock_small", 9.7, 10.2], ["bush_round", 12.2, 10.3],
		["bush_round", -11.5, 9.5], ["bush_low", -10.2, 10.6], ["rock_small", -10.0, 8.7], ["rock_medium", -14.5, -4.0], ["bush_low", -13.2, -4.9],
		["bush_round", 14.0, -6.5], ["bush_low", 12.7, -7.6], ["rock_large", 3.0, 19.0], ["bush_round", 5.0, 20.0], ["bush_low", 1.2, 19.8],
		["rock_medium", -5.0, -15.0], ["bush_round", -7.0, -16.0], ["bush_round", -22.0, 18.0], ["rock_large", -25.0, 6.0], ["bush_round", 24.0, 12.0], ["rock_large", 20.0, -20.0]]
	var i := 0
	for p in placed:
		i += 1
		var s := rng.randf_range(0.85, 1.2)
		kids.append(_inst(p[0], "%s_%d" % [String(p[0]).to_pascal_case(), i],
			Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * s), Vector3(p[1], 0, p[2]))))
	_scene("heartland_dressing", Node3D.new(), kids)
