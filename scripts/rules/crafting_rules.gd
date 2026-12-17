class_name CraftingRules
extends RefCounted
## Pure crafting rules (port of the Roblox CraftingRules, M3).
##
## apply(inventory, recipe) performs one craft on an inventory array IN PLACE and
## is all-or-nothing: it works on a private copy and writes the result back only
## if every step succeeded.
## Order inside a craft:
##   1. every input present   -> else "NotEnough"
##   2. remove every input     (may free a slot)
##   3. add every output       -> else "NoSpace"
## Capacity is checked AFTER removal, so a craft that empties a stack can reuse it.
##
## validate_config(config, items) checks the recipe tables at startup.

const MAX_ID_LENGTH := 64
const MAX_STATION_RANGE := 10.0 # metres


static func _copy_inventory(inventory: Array) -> Array:
	var out: Array = []
	for stack in inventory:
		out.append({"item_id": stack["item_id"], "quantity": stack["quantity"]})
	return out


## One craft, in place, all-or-nothing. Returns {"ok", "reason"}.
static func apply(inventory: Array, recipe: Dictionary) -> Dictionary:
	for input in recipe["inputs"]:
		if InventoryRules.count(inventory, input["item_id"]) < int(input["quantity"]):
			return {"ok": false, "reason": "NotEnough"}
	var work := _copy_inventory(inventory)
	for input in recipe["inputs"]:
		if not InventoryRules.remove(work, input["item_id"], input["quantity"])["ok"]:
			return {"ok": false, "reason": "NotEnough"}
	for output in recipe["outputs"]:
		var r := InventoryRules.add(work, output["item_id"], output["quantity"])
		if not r["ok"]:
			return {"ok": false, "reason": "NoSpace" if r["reason"] == "NoSpace" else "BadRecipe"}
	# every step succeeded: write the result back into the caller's array
	inventory.clear()
	inventory.append_array(work)
	return {"ok": true, "reason": ""}


static func _valid_id(id: Variant) -> bool:
	if typeof(id) != TYPE_STRING or id.is_empty() or id.length() > MAX_ID_LENGTH:
		return false
	for c in id:
		if not (c == "_" or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9")):
			return false
	return true


static func _check_amounts(errors: Array[String], where: String, list: Variant, items: Dictionary, is_input: bool) -> void:
	if typeof(list) != TYPE_ARRAY or list.is_empty():
		errors.append("%s: must be a non-empty array" % where)
		return
	var seen := {}
	for i in list.size():
		var amount: Variant = list[i]
		var at := "%s[%d]" % [where, i]
		if typeof(amount) != TYPE_DICTIONARY:
			errors.append("%s: not a dictionary" % at)
			continue
		var item_id: Variant = amount.get("item_id")
		var item: Variant = items.get(item_id) if typeof(item_id) == TYPE_STRING else null
		if item == null:
			errors.append("%s: unknown item %s" % [at, str(item_id)])
		elif is_input and item.has("tool"):
			errors.append("%s: consumes tool item %s (forbidden: starter-axe rack rule)" % [at, item_id])
		var q: Variant = amount.get("quantity")
		if not InventoryRules.is_positive_integer(q):
			errors.append("%s: quantity must be a positive integer, got %s" % [at, str(q)])
		elif item != null and int(q) > int(item["max_stack"]) * ItemConfig.MAX_SLOTS:
			errors.append("%s: quantity larger than a full pack can hold" % at)
		if typeof(item_id) == TYPE_STRING:
			if seen.has(item_id):
				errors.append("%s: item %s listed twice" % [at, item_id])
			seen[item_id] = true


## Returns {"ok": bool, "errors": Array[String]}. items defaults to ItemConfig.ITEMS.
static func validate_config(config: Variant, items: Dictionary = ItemConfig.ITEMS) -> Dictionary:
	var errors: Array[String] = []
	if typeof(config) != TYPE_DICTIONARY or typeof(config.get("recipes")) != TYPE_DICTIONARY or typeof(config.get("stations")) != TYPE_DICTIONARY:
		return {"ok": false, "errors": ["config must have recipes and stations dictionaries"]}
	var cd: Variant = config.get("craft_cooldown_seconds")
	if not ((typeof(cd) == TYPE_FLOAT or typeof(cd) == TYPE_INT) and cd > 0):
		errors.append("craft_cooldown_seconds must be a positive number")
	for id in config["stations"]:
		var station: Variant = config["stations"][id]
		if not _valid_id(id):
			errors.append("station id %s is invalid" % str(id))
		if typeof(station) != TYPE_DICTIONARY or typeof(station.get("display_name")) != TYPE_STRING or typeof(station.get("action_text")) != TYPE_STRING:
			errors.append("station %s: needs display_name and action_text" % str(id))
		else:
			var r: Variant = station.get("interact_range")
			if not ((typeof(r) == TYPE_FLOAT or typeof(r) == TYPE_INT) and r > 0 and r <= MAX_STATION_RANGE):
				errors.append("station %s: interact_range must be in (0, %s]" % [str(id), str(MAX_STATION_RANGE)])
	for id in config["recipes"]:
		var where := "recipe %s" % str(id)
		var recipe: Variant = config["recipes"][id]
		if not _valid_id(id):
			errors.append("%s: id is invalid" % where)
		if typeof(recipe) != TYPE_DICTIONARY:
			errors.append("%s: not a dictionary" % where)
			continue
		if typeof(recipe.get("display_name")) != TYPE_STRING:
			errors.append("%s: needs display_name" % where)
		if typeof(recipe.get("station")) != TYPE_STRING or not config["stations"].has(recipe["station"]):
			errors.append("%s: unknown station %s" % [where, str(recipe.get("station"))])
		_check_amounts(errors, where + ".inputs", recipe.get("inputs"), items, true)
		_check_amounts(errors, where + ".outputs", recipe.get("outputs"), items, false)
	return {"ok": errors.is_empty(), "errors": errors}
