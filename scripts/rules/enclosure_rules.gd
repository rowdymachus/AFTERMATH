class_name EnclosureRules
extends RefCounted
## Anti-trap check for wall placement (port of the Roblox EnclosureRules, design v3.2-2).
## Walls lie on the edges of the GRID cell grid (StructureGeometry.edge_key). A player
## "can escape" if a flood fill from their cell reaches the border ring of a window
## centred on that cell:
##   window = cells with |dx| <= R and |dz| <= R  (R = ENCLOSE_RADIUS_CELLS = 8, 17 x 17 cells)
##   escape = reaching any cell with |dx| = R or |dz| = R
##   map    = cells outside MAP_MIN_CELL..MAP_MAX_CELL are not traversable
## A placement is refused only if some player could escape BEFORE and cannot AFTER
## (an already enclosed player never blocks other walls). Detected iff every cell
## reachable from the player lies within R - 1 cells on both axes. Larger enclosures
## and non-wall geometry are not detected (documented limit).
## Single-player now: `players` is one position; the shape stays a list for G3.


static func _in_map(x: int, z: int) -> bool:
	return x >= StructureConfig.MAP_MIN_CELL and x <= StructureConfig.MAP_MAX_CELL \
		and z >= StructureConfig.MAP_MIN_CELL and z <= StructureConfig.MAP_MAX_CELL


## walls: edge_key -> true. extra: one more blocked key ("" = none).
static func can_escape(walls: Dictionary, px: float, pz: float, extra: String = "") -> bool:
	var g := StructureConfig.GRID
	var r := StructureConfig.ENCLOSE_RADIUS_CELLS
	var sx := int(floorf(px / g))
	var sz := int(floorf(pz / g))
	var seen := {Vector2i(sx, sz): true}
	var q: Array[Vector2i] = [Vector2i(sx, sz)]
	var head := 0
	while head < q.size():
		var c := q[head]
		head += 1
		if absi(c.x - sx) >= r or absi(c.y - sz) >= r:
			return true
		var moves := [
			[Vector2i(c.x + 1, c.y), StructureGeometry.edge_key_idx(1, c.x + 1, c.y)],
			[Vector2i(c.x - 1, c.y), StructureGeometry.edge_key_idx(1, c.x, c.y)],
			[Vector2i(c.x, c.y + 1), StructureGeometry.edge_key_idx(0, c.x, c.y + 1)],
			[Vector2i(c.x, c.y - 1), StructureGeometry.edge_key_idx(0, c.x, c.y)],
		]
		for m in moves:
			var cell: Vector2i = m[0]
			var e: String = m[1]
			if not seen.has(cell) and _in_map(cell.x, cell.y) and not walls.has(e) and e != extra:
				seen[cell] = true
				q.append(cell)
	return false


## players: Array of Vector2 (x, z). Returns true = refuse.
static func would_enclose(walls: Dictionary, candidate_key: String, players: Array) -> bool:
	for p in players:
		if can_escape(walls, p.x, p.y) and not can_escape(walls, p.x, p.y, candidate_key):
			return true
	return false
