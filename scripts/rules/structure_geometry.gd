class_name StructureGeometry
extends RefCounted
## The one place that turns (type, x, z, rotation, base height) into geometry, so the
## session's validation, the built scene and the client's preview never disagree.
## Port of the Roblox StructureGeometry (M7 design v3.2); pure, no nodes.
##
## Grid rule: walls lie ON grid lines, end to end. Rotation 0 runs along X
## (centre x = G*k + G/2, z = G*m); rotation 1 runs along Z (centre x = G*k,
## z = G*m + G/2). A wall blocks exactly one edge between two cells; edge_key()
## names that edge for EnclosureRules. Adapted: keys use integer grid indices
## ("rot:k:m") instead of formatted world coordinates, so float printing can never
## produce two keys for one edge.

## Overlap-box ends are pulled in this far, so walls meeting end to end or at a
## corner do not count as overlapping.
const END_INSET := 0.35


## Snapped centre for a requested point and rotation.
static func snap(x: float, z: float, rot: int) -> Vector2:
	var g := StructureConfig.GRID
	if rot == 0:
		return Vector2(floorf(x / g) * g + g / 2.0, floorf(z / g + 0.5) * g)
	return Vector2(floorf(x / g + 0.5) * g, floorf(z / g) * g + g / 2.0)


static func edge_key_idx(rot: int, k: int, m: int) -> String:
	return "%d:%d:%d" % [rot, k, m]


## Edge key of a SNAPPED centre.
static func edge_key(cx: float, cz: float, rot: int) -> String:
	var g := StructureConfig.GRID
	if rot == 0:
		return edge_key_idx(0, int(floorf(cx / g)), int(roundf(cz / g)))
	return edge_key_idx(1, int(roundf(cx / g)), int(floorf(cz / g)))


## Validates a raw request. Returns "" or a reason.
static func validate_request(type_id: Variant, x: Variant, z: Variant, rot: Variant) -> String:
	if typeof(type_id) != TYPE_STRING or type_id.is_empty() or type_id.length() > 64 or not StructureConfig.STRUCTURES.has(type_id):
		return "UnknownStructure"
	for v in [x, z]:
		if not (typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and is_finite(v))):
			return "BadPosition"
		if absf(v) > StructureConfig.COORD_LIMIT:
			return "BadPosition"
	var rot_ok: bool = (typeof(rot) == TYPE_INT and (rot == 0 or rot == 1)) \
		or (typeof(rot) == TYPE_FLOAT and (rot == 0.0 or rot == 1.0))
	if not rot_ok:
		return "BadRotation"
	return ""


## Ground sample points (x, z): centre and four corners, slightly inside the footprint.
static func ground_points(type_id: String, cx: float, cz: float, rot: int) -> Array[Vector2]:
	var d: Dictionary = StructureConfig.STRUCTURES[type_id]
	var hw: float = d["width"] / 2.0 - 0.05
	var ht: float = d["thickness"] / 2.0 - 0.05
	var out: Array[Vector2] = []
	for p in [Vector2(0, 0), Vector2(hw, ht), Vector2(-hw, ht), Vector2(hw, -ht), Vector2(-hw, -ht)]:
		var w: Vector2 = p if rot == 0 else Vector2(p.y, p.x)
		out.append(Vector2(cx + w.x, cz + w.y))
	return out


## heights[i] / normals_y[i] belong to ground_points()[i]; null = no ground hit.
## Returns {"ok", "reason", "base_y", "height"}. The wall stands on the lowest point
## and is tall enough that its top is still `height` above the highest one.
static func ground_fit(type_id: String, heights: Array, normals_y: Array) -> Dictionary:
	var d: Dictionary = StructureConfig.STRUCTURES[type_id]
	if heights.size() != 5 or normals_y.size() != 5:
		return {"ok": false, "reason": "NoGround"}
	var lo := INF
	var hi := -INF
	for i in 5:
		var h: Variant = heights[i]
		if not ((typeof(h) == TYPE_FLOAT or typeof(h) == TYPE_INT) and is_finite(h)):
			return {"ok": false, "reason": "NoGround"}
		var ny: Variant = normals_y[i]
		if not ((typeof(ny) == TYPE_FLOAT or typeof(ny) == TYPE_INT) and is_finite(ny)) or ny < StructureConfig.MIN_GROUND_NORMAL_Y:
			return {"ok": false, "reason": "TooSteep"}
		lo = minf(lo, h)
		hi = maxf(hi, h)
	if hi - lo > StructureConfig.MAX_GROUND_SPREAD + 1e-6:
		return {"ok": false, "reason": "Uneven"}
	return {"ok": true, "reason": "", "base_y": lo, "height": float(d["height"]) + (hi - lo)}


## Axis-aligned box that must be empty of other bodies: {"center": Vector3, "size": Vector3}
## in WORLD axes (rotation already applied, walls only turn by 90 degrees).
static func overlap_box(type_id: String, cx: float, base_y: float, cz: float, rot: int, h: float) -> Dictionary:
	var d: Dictionary = StructureConfig.STRUCTURES[type_id]
	var along: float = d["width"] - 2.0 * END_INSET
	var across: float = d["thickness"] - 0.1
	var size := Vector3(along, h - 0.1, across) if rot == 0 else Vector3(across, h - 0.1, along)
	return {"center": Vector3(cx, base_y + h / 2.0 + 0.05, cz), "size": size}


## Footprint grown by `margin` on every side, world axes (keep-clear checks).
static func clear_box(type_id: String, cx: float, base_y: float, cz: float, rot: int, h: float, margin: float) -> Dictionary:
	var d: Dictionary = StructureConfig.STRUCTURES[type_id]
	var along: float = d["width"] + 2.0 * margin
	var across: float = d["thickness"] + 2.0 * margin
	var size := Vector3(along, h + 2.0 * margin, across) if rot == 0 else Vector3(across, h + 2.0 * margin, along)
	return {"center": Vector3(cx, base_y + h / 2.0, cz), "size": size}


static func box_contains_xz(box: Dictionary, p: Vector3) -> bool:
	var c: Vector3 = box["center"]
	var s: Vector3 = box["size"]
	return absf(p.x - c.x) <= s.x / 2.0 and absf(p.z - c.z) <= s.z / 2.0
