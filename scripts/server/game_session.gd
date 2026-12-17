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
var nodes: Dictionary = {}      ## node_id -> {"type", "position": Vector3, "remaining", "respawn_at"}
var stations: Dictionary = {}   ## station_id -> {"type", "position": Vector3}
var givers: Dictionary = {}     ## giver_id -> {"position": Vector3}
var player_position_provider: Callable = func() -> Vector3: return Vector3.ZERO
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

var _last_harvest_at := -INF
var _last_craft_at := -INF
var dirty := false


func _init(loaded_save: Dictionary) -> void:
	assert(SaveSchema.check_invariants(loaded_save) == "", "GameSession needs a normalized save")
	save = loaded_save


# ---------------------------------------------------------------- world registration (trusted side)

func register_node(node_id: String, node_type: String, position: Vector3) -> void:
	assert(ResourceConfig.NODE_TYPES.has(node_type), "unknown node type " + node_type)
	nodes[node_id] = {"type": node_type, "position": position,
		"remaining": ResourceConfig.NODE_TYPES[node_type]["harvests_per_node"], "respawn_at": 0.0}


func register_station(station_id: String, station_type: String, position: Vector3) -> void:
	assert(RecipeConfig.STATIONS.has(station_type), "unknown station type " + station_type)
	stations[station_id] = {"type": station_type, "position": position}


func register_giver(giver_id: String, position: Vector3) -> void:
	givers[giver_id] = {"position": position}


# ---------------------------------------------------------------- intents

## The single entry point for client requests. Returns {"ok", "reason", ...}.
func handle_intent(intent: Variant) -> Dictionary:
	if typeof(intent) != TYPE_DICTIONARY or typeof(intent.get("kind")) != TYPE_STRING:
		return _no("BadIntent")
	match intent["kind"]:
		"harvest":
			return _harvest(intent.get("node_id"))
		"craft":
			return _craft(intent.get("station_id"), intent.get("recipe_id"))
		"take_tool":
			return _take_tool(intent.get("giver_id"))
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
	if node["remaining"] <= 0:
		if now < node["respawn_at"]:
			return _no("Depleted")
		node["remaining"] = cfg["harvests_per_node"] # regrown
	if not _in_range(node["position"], cfg["interact_range"]):
		return _no("TooFar")
	if not _has_tool(cfg["required_tool_kind"], cfg["min_tool_tier"]):
		return _no("NoTool")
	var result := _commit(func(draft: Dictionary) -> Dictionary:
		return InventoryRules.add(draft["inventory"], cfg["yield_item_id"], cfg["yield_per_harvest"]))
	if not result["ok"]:
		return _no("InventoryFull" if result["reason"] == "NoSpace" else result["reason"])
	_last_harvest_at = now
	node["remaining"] -= 1
	if node["remaining"] <= 0:
		node["respawn_at"] = now + cfg["respawn_seconds"]
	return {"ok": true, "reason": "", "item_id": cfg["yield_item_id"], "quantity": cfg["yield_per_harvest"], "remaining": node["remaining"]}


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
	if InventoryRules.count(save["inventory"], ResourceConfig.STARTER_TOOL) > 0:
		return _no("AlreadyOwned")
	var result := _commit(func(draft: Dictionary) -> Dictionary:
		return InventoryRules.add(draft["inventory"], ResourceConfig.STARTER_TOOL, 1))
	if not result["ok"]:
		return _no("InventoryFull" if result["reason"] == "NoSpace" else result["reason"])
	return {"ok": true, "reason": ""}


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
