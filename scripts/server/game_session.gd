class_name GameSession
extends RefCounted
## The trusted side of the authority boundary (plan v1, correction 1).
##
## Clients (input, UI, scenes) never change game state. They send INTENTS:
## plain Dictionaries that name what the player wants ("harvest node oak_3").
## This class checks every intent against the rules and the state it owns, and is
## the only code that mutates the save. In single-player this is an architectural
## boundary, not anti-cheat: a local player can always edit their own files.
## When G3 adds a separate server process, this class moves there unchanged and the
## client side sends the same intents over the protocol.
##
## Never trusted from an intent: quantities, recipe contents, positions, tool
## ownership. Intents carry ids only. Positions come from the world adapter (the
## physics/scene side, which this process trusts) via player_position_provider.
##
## Every mutation is all-or-nothing on a draft copy; the draft must pass
## SaveSchema.check_invariants() before it replaces the live state.

signal state_changed(save: Dictionary) ## after every committed mutation (UI, autosave)

const MAX_ID_LENGTH := 64

var save: Dictionary
var nodes: Dictionary = {}      ## node_id -> {"type", "position": Vector3}; harvest state lives in save.resources
var stations: Dictionary = {}   ## station_id -> {"type", "position": Vector3}
var givers: Dictionary = {}     ## giver_id -> {"position": Vector3}
var spawns: Array[Vector3] = [] ## player spawn points (kept clear of structures)
var player_position_provider: Callable = func() -> Vector3: return Vector3.ZERO
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0
## Real-world time (unix seconds) for state that outlives the session: tree regrowth.
var wall_clock: Callable = func() -> int: return int(Time.get_unix_time_from_system())
## World queries the session trusts (physics side). Defaults describe flat empty ground.
## ground_provider(points: Array[Vector2]) -> {"heights": Array, "normals_y": Array}
var ground_provider: Callable = func(points: Array[Vector2]) -> Dictionary:
	var h: Array = []
	var n: Array = []
	for _p in points:
		h.append(0.0)
		n.append(1.0)
	return {"heights": h, "normals_y": n}
## overlap_provider(box: {"center", "size"}) -> true when another body is in the box
## (terrain props, the player's own walls are checked by edge key instead).
var overlap_provider: Callable = func(_box: Dictionary) -> bool: return false

## Movement sanity (MovementRules). Empty = checking off (pure unit tests without a
## world). The world adapter starts it and feeds observed samples.
var movement: Dictionary = {}
var movement_config: Dictionary = MovementRules.CONFIG

var _last_harvest_at := -INF
var _last_craft_at := -INF
var _last_build_at := -INF
var dirty := false


func _init(loaded_save: Dictionary) -> void:
	assert(SaveSchema.check_invariants(loaded_save) == "", "GameSession needs a normalized save")
	save = loaded_save
	claims_note = normalize_claims(save)
	if claims_note != "":
		dirty = true


## The starter axe is a ONE-TIME claim per player, recorded durably in "claims" (player
## file) in the same commit as the axe itself. Migration: an older save that already
## holds the starter axe (or bad claims data) gets the claim set - never cleared.
const CLAIMS := "claims"
const STARTER_CLAIM := "starter_axe"
var claims_note := ""


static func normalize_claims(data: Dictionary) -> String:
	var notes: Array[String] = []
	if typeof(data.get(CLAIMS)) != TYPE_DICTIONARY:
		if data.has(CLAIMS):
			# a damaged record must never reset the one-time claim: fail closed (claimed)
			data[CLAIMS] = {STARTER_CLAIM: true}
			notes.append("claims record was damaged; kept as claimed")
		else:
			data[CLAIMS] = {}
	var c: Dictionary = data[CLAIMS]
	if c.has(STARTER_CLAIM) and not _is_true(c[STARTER_CLAIM]):
		c[STARTER_CLAIM] = true        # any odd value is read as "claimed" (fail closed)
		notes.append("starter claim had a bad value; kept as claimed")
	if InventoryRules.count(data["inventory"], ResourceConfig.STARTER_TOOL) > 0 and not _is_true(c.get(STARTER_CLAIM)):
		c[STARTER_CLAIM] = true
		notes.append("starter axe already owned: claim recorded")
	return "; ".join(notes)


static func _is_true(v: Variant) -> bool:
	return typeof(v) == TYPE_BOOL and v == true


## Invariant used by every commit: holding the starter axe implies the claim is recorded.
static func claims_problem(data: Dictionary) -> String:
	if typeof(data.get(CLAIMS)) != TYPE_DICTIONARY:
		return "claims missing"
	if InventoryRules.count(data["inventory"], ResourceConfig.STARTER_TOOL) > 0 and not _is_true(data[CLAIMS].get(STARTER_CLAIM)):
		return "starter axe held without a recorded claim"
	return ""


# ---------------------------------------------------------------- world registration (trusted side)

## Node ids must be stable and unique: they key the saved resource state.
## Returns false (and registers nothing) for a duplicate, invalid id or unknown type.
func register_node(node_id: String, node_type: String, position: Vector3) -> bool:
	if not _valid_id(node_id) or nodes.has(node_id) or not ResourceConfig.NODE_TYPES.has(node_type):
		push_error("GameSession: refused node registration '%s' (%s)" % [node_id, node_type])
		return false
	nodes[node_id] = {"type": node_type, "position": position}
	return true


## Harvests left on a node right now (regrown nodes count as full). Read-only.
func node_remaining(node_id: String) -> int:
	var cfg: Dictionary = ResourceConfig.NODE_TYPES[nodes[node_id]["type"]]
	var e: Variant = save["resources"].get(node_id)
	if e == null:
		return cfg["harvests_per_node"]
	if e["remaining"] <= 0 and int(wall_clock.call()) >= e["regrow_at"]:
		return cfg["harvests_per_node"]
	return e["remaining"]


func register_station(station_id: String, station_type: String, position: Vector3) -> void:
	assert(RecipeConfig.STATIONS.has(station_type), "unknown station type " + station_type)
	stations[station_id] = {"type": station_type, "position": position}


func register_giver(giver_id: String, position: Vector3) -> void:
	givers[giver_id] = {"position": position}


## Spawn points count as fixtures for the keep-clear rule (Roblox StructureConfig:
## "resource nodes, workstations, tool racks, spawns"), so no wall can be built where
## the player appears on the next load.
func register_spawn(position: Vector3) -> void:
	spawns.append(position)


# ---------------------------------------------------------------- intents

# ---------------------------------------------------------------- movement (trusted side feeds it)

func start_movement(position: Vector3) -> void:
	movement = MovementRules.new_state(position, clock.call(), movement_config)


## Deliberate move by the game itself (spawn, respawn): new baseline + grace.
func reset_movement(position: Vector3) -> void:
	if movement.is_empty():
		start_movement(position)
	else:
		MovementRules.reset(movement, position, clock.call(), movement_config["spawn_grace_seconds"])


## One observed sample. Returns MovementRules.step's {"verdict", "info"}.
func observe_movement(sample: Dictionary) -> Dictionary:
	if movement.is_empty():
		return {"verdict": "Inactive", "info": {}}
	return MovementRules.step(movement, sample, movement_config)


func _movement_ok() -> Dictionary:
	if movement.is_empty():
		return {"ok": true, "reason": ""}
	return MovementRules.is_plausible(movement, clock.call(), movement_config)


## The single entry point for client requests. Returns {"ok", "reason", ...}.
func handle_intent(intent: Variant) -> Dictionary:
	if typeof(intent) != TYPE_DICTIONARY or typeof(intent.get("kind")) != TYPE_STRING:
		return _no("BadIntent")
	if not intent["kind"] in ["harvest", "craft", "take_tool", "place", "dismantle"]:
		return _no("BadIntent")
	# Actions need a believable position (MovementRules): refused right after an
	# impossible move, during spawn grace, or when samples are stale.
	var moved := _movement_ok()
	if not moved["ok"]:
		return _no(moved["reason"])
	match intent["kind"]:
		"harvest":
			return _harvest(intent.get("node_id"))
		"craft":
			return _craft(intent.get("station_id"), intent.get("recipe_id"))
		"take_tool":
			return _take_tool(intent.get("giver_id"))
		"place":
			return _place(intent.get("type"), intent.get("x"), intent.get("z"), intent.get("r"))
		"dismantle":
			return _dismantle(intent.get("key"))
	return _no("BadIntent")


func _harvest(node_id: Variant) -> Dictionary:
	if not _valid_id(node_id):
		return _no("BadIntent")
	var now: float = clock.call()
	if now - _last_harvest_at < ResourceConfig.HARVEST_COOLDOWN_SECONDS:
		return _no("Cooldown")
	if not nodes.has(node_id):
		return _no("UnknownNode")
	var node: Dictionary = nodes[node_id]
	var cfg: Dictionary = ResourceConfig.NODE_TYPES[node["type"]]
	var remaining := node_remaining(node_id)
	if remaining <= 0:
		return _no("Depleted")
	if not _in_range(node["position"], cfg["interact_range"]):
		return _no("TooFar")
	if not _has_tool(cfg["required_tool_kind"], cfg["min_tool_tier"]):
		return _no("NoTool")
	var left := remaining - 1
	var regrow_at: int = int(wall_clock.call()) + int(cfg["respawn_seconds"]) if left <= 0 else 0
	var result := _commit(func(draft: Dictionary) -> Dictionary:
		var r := InventoryRules.add(draft["inventory"], cfg["yield_item_id"], cfg["yield_per_harvest"])
		if r["ok"]:
			draft["resources"][node_id] = {"remaining": left, "regrow_at": regrow_at}
		return r)
	if not result["ok"]:
		return _no("InventoryFull" if result["reason"] == "NoSpace" else result["reason"])
	_last_harvest_at = now
	return {"ok": true, "reason": "", "item_id": cfg["yield_item_id"], "quantity": cfg["yield_per_harvest"], "remaining": left}


func _craft(station_id: Variant, recipe_id: Variant) -> Dictionary:
	if not _valid_id(station_id) or not _valid_id(recipe_id):
		return _no("BadIntent")
	var now: float = clock.call()
	if now - _last_craft_at < RecipeConfig.CRAFT_COOLDOWN_SECONDS:
		return _no("Cooldown")
	if not stations.has(station_id):
		return _no("UnknownStation")
	if not RecipeConfig.RECIPES.has(recipe_id):
		return _no("UnknownRecipe")
	var station: Dictionary = stations[station_id]
	var recipe: Dictionary = RecipeConfig.RECIPES[recipe_id]
	if recipe["station"] != station["type"]:
		return _no("WrongStation")
	if not _in_range(station["position"], RecipeConfig.STATIONS[station["type"]]["interact_range"]):
		return _no("TooFar")
	var result := _commit(func(draft: Dictionary) -> Dictionary:
		return CraftingRules.apply(draft["inventory"], recipe))
	if not result["ok"]:
		return _no(result["reason"])
	_last_craft_at = now
	return {"ok": true, "reason": ""}


func _take_tool(giver_id: Variant) -> Dictionary:
	if not _valid_id(giver_id):
		return _no("BadIntent")
	if not givers.has(giver_id):
		return _no("UnknownGiver")
	if not _in_range(givers[giver_id]["position"], ResourceConfig.GIVER_INTERACT_RANGE):
		return _no("TooFar")
	# durable one-time claim: once taken, never again - even if the axe is later gone
	if _is_true(save[CLAIMS].get(STARTER_CLAIM)):
		return _no("AlreadyClaimed")
	var result := _commit(func(draft: Dictionary) -> Dictionary:
		var r := InventoryRules.add(draft["inventory"], ResourceConfig.STARTER_TOOL, 1)
		if r["ok"]:
			draft[CLAIMS][STARTER_CLAIM] = true    # same commit as the axe
		return r)
	if not result["ok"]:
		return _no("InventoryFull" if result["reason"] == "NoSpace" else result["reason"])
	return {"ok": true, "reason": ""}


## Place a structure. x/z are the REQUESTED point (snapped here); everything else
## (height, base, cost) comes from config and the trusted world queries.
func _place(type_id: Variant, x: Variant, z: Variant, rot_in: Variant) -> Dictionary:
	var now: float = clock.call()
	var plan := _plan_place(type_id, x, z, rot_in, now, true)
	if not plan["ok"]:
		return _no(plan["reason"])
	var cost: Dictionary = plan["cost"]
	var record: Dictionary = plan["record"]
	var result := _commit(func(draft: Dictionary) -> Dictionary:
		var r := InventoryRules.remove(draft["inventory"], cost["item_id"], cost["quantity"])
		if not r["ok"]:
			return r
		draft["structures"].append(record)
		return r)
	if not result["ok"]:
		return _no(result["reason"])
	_last_build_at = now
	return {"ok": true, "reason": "", "key": plan["key"], "record": record}


## Read-only dry run of a placement for the client's build preview. Runs the same
## checks as a real place (minus the cooldown, which only applies to commits) and
## also reports missing materials, but changes NOTHING. The client may draw what it
## returns; a real place is still decided by handle_intent.
## Returns {"ok", "reason", "key", "center": Vector3, "rot", "height"}; center/rot are
## present whenever the request itself was well-formed.
func preview_place(type_id: Variant, x: Variant, z: Variant, rot_in: Variant) -> Dictionary:
	var plan := _plan_place(type_id, x, z, rot_in, clock.call(), false)
	if plan["ok"]:
		var cost: Dictionary = plan["cost"]
		if InventoryRules.count(save["inventory"], cost["item_id"]) < int(cost["quantity"]):
			plan["ok"] = false
			plan["reason"] = "NotEnough"
	return plan


## All placement checks, no mutation. Shared by _place and preview_place.
func _plan_place(type_id: Variant, x: Variant, z: Variant, rot_in: Variant, now: float, check_cooldown: bool) -> Dictionary:
	var bad := StructureGeometry.validate_request(type_id, x, z, rot_in)
	if bad != "":
		return _no(bad)
	var rot := int(rot_in)
	var def: Dictionary = StructureConfig.STRUCTURES[type_id]
	var c := StructureGeometry.snap(float(x), float(z), rot)
	var key := StructureGeometry.edge_key(c.x, c.y, rot)
	var out := {"ok": false, "reason": "", "key": key, "center": Vector3(c.x, 0.0, c.y), "rot": rot,
		"height": float(def["height"]), "cost": def["cost"]}
	var fail := func(reason: String) -> Dictionary:
		out["reason"] = reason
		return out
	if check_cooldown and now - _last_build_at < StructureConfig.COOLDOWN_SECONDS:
		return fail.call("Cooldown")
	if save["structures"].size() >= StructureConfig.MAX_STRUCTURES:
		return fail.call("TooMany")
	if _find_structure(key) >= 0:
		return fail.call("Occupied")
	var player: Vector3 = player_position_provider.call()
	if Vector2(player.x, player.z).distance_to(c) > StructureConfig.PLACE_RANGE + ResourceConfig.RANGE_TOLERANCE:
		return fail.call("TooFar")
	var ground: Variant = ground_provider.call(StructureGeometry.ground_points(type_id, c.x, c.y, rot))
	if typeof(ground) != TYPE_DICTIONARY or typeof(ground.get("heights")) != TYPE_ARRAY or typeof(ground.get("normals_y")) != TYPE_ARRAY:
		return fail.call("NoGround") # fail closed on a broken world query
	var fit := StructureGeometry.ground_fit(type_id, ground["heights"], ground["normals_y"])
	if not fit["ok"]:
		return fail.call(fit["reason"])
	var base_y: float = fit["base_y"]
	var h: float = fit["height"]
	out["center"] = Vector3(c.x, base_y, c.y)
	out["height"] = h
	if StructureGeometry.box_contains_xz(StructureGeometry.clear_box(type_id, c.x, base_y, c.y, rot, h, StructureConfig.KEEP_CLEAR_OF_PLAYER), player):
		return fail.call("PlayerInTheWay")
	var fixture_box := StructureGeometry.clear_box(type_id, c.x, base_y, c.y, rot, h, StructureConfig.KEEP_CLEAR_OF_FIXTURES)
	for group in [nodes, stations, givers]:
		for id in group:
			if StructureGeometry.box_contains_xz(fixture_box, group[id]["position"]):
				return fail.call("TooCloseToFixture")
	for sp in spawns:
		if StructureGeometry.box_contains_xz(fixture_box, sp):
			return fail.call("TooCloseToFixture")
	if overlap_provider.call(StructureGeometry.overlap_box(type_id, c.x, base_y, c.y, rot, h)) != false: # anything but a clear "false" blocks
		return fail.call("Blocked")
	if EnclosureRules.would_enclose(_wall_set(), key, [Vector2(player.x, player.z)]):
		return fail.call("WouldEnclose")
	out["ok"] = true
	out["record"] = {"type": type_id, "x": c.x, "y": base_y, "z": c.y, "r": rot, "h": h}
	return out


func _dismantle(key: Variant) -> Dictionary:
	if typeof(key) != TYPE_STRING or key.length() > MAX_ID_LENGTH:
		return _no("BadIntent")
	var now: float = clock.call()
	if now - _last_build_at < StructureConfig.COOLDOWN_SECONDS:
		return _no("Cooldown")
	var i := _find_structure(key)
	if i < 0:
		return _no("UnknownStructure")
	var rec: Dictionary = save["structures"][i]
	var player: Vector3 = player_position_provider.call()
	if Vector2(player.x, player.z).distance_to(Vector2(rec["x"], rec["z"])) > StructureConfig.DISMANTLE_RANGE + ResourceConfig.RANGE_TOLERANCE:
		return _no("TooFar")
	var refund: Dictionary = StructureConfig.STRUCTURES[rec["type"]]["refund"] if StructureConfig.STRUCTURES.has(rec["type"]) else {}
	var result := _commit(func(draft: Dictionary) -> Dictionary:
		draft["structures"].remove_at(i)
		if refund.is_empty():
			return {"ok": true, "reason": ""}
		return InventoryRules.add(draft["inventory"], refund["item_id"], refund["quantity"]))
	if not result["ok"]:
		return _no("InventoryFull" if result["reason"] == "NoSpace" else result["reason"])
	_last_build_at = now
	return {"ok": true, "reason": "", "key": key}


## Edge key -> index in save.structures, or -1.
func _find_structure(key: String) -> int:
	for i in save["structures"].size():
		var s: Dictionary = save["structures"][i]
		if StructureGeometry.edge_key(s["x"], s["z"], int(s["r"])) == key:
			return i
	return -1


func _wall_set() -> Dictionary:
	var w := {}
	for s in save["structures"]:
		w[StructureGeometry.edge_key(s["x"], s["z"], int(s["r"]))] = true
	return w


# ---------------------------------------------------------------- helpers

## Runs `change` on a deep copy. Replaces the live save only if the change succeeded
## AND the draft passes the schema invariants. Returns the change's result, or
## {"ok": false, "reason": "Invariant"} when the invariants refused the draft.
func _commit(change: Callable) -> Dictionary:
	var draft: Dictionary = save.duplicate(true)
	var r: Dictionary = change.call(draft)
	if not r["ok"]:
		return r
	var problem := SaveSchema.check_invariants(draft)
	if problem == "":
		problem = claims_problem(draft)
	if problem != "":
		push_error("GameSession: change refused by invariants: " + problem)
		return {"ok": false, "reason": "Invariant"}
	save = draft
	dirty = true
	state_changed.emit(save)
	return r


func _has_tool(kind: String, min_tier: int) -> bool:
	for stack in save["inventory"]:
		var id: String = stack["item_id"]
		if not ItemConfig.has_item(id):
			continue
		var tool: Variant = ItemConfig.ITEMS[id].get("tool")
		if tool != null and tool["kind"] == kind and int(tool["tier"]) >= min_tier:
			return true
	return false


func _in_range(target: Vector3, interact_range: float) -> bool:
	var p: Vector3 = player_position_provider.call()
	return p.distance_to(target) <= interact_range + ResourceConfig.RANGE_TOLERANCE


static func _valid_id(id: Variant) -> bool:
	if typeof(id) != TYPE_STRING or id.is_empty() or id.length() > MAX_ID_LENGTH:
		return false
	for c in id:
		if not (c == "_" or c == ":" or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9")):
			return false
	return true


static func _no(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason}
