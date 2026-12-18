class_name SaveSchema
extends RefCounted
## Pure save-data rules (adapted from the Roblox ProfileSchema, M1-M7).
## No file I/O here: the SaveBackend reads and writes bytes; this module owns the shape.
##
##   create_template()    default save
##   migrate()            sequential schema upgrades
##   normalize()          run once after load: fill missing fields, QUARANTINE invalid
##                        values (never delete), log every repair
##   check_invariants()   strict check after every gameplay change; repairs nothing
##   to_json()/from_json() the on-disk encoding
##
## Rules kept from Roblox:
##   - invalid value-bearing data moves to data.quarantine with a reason, never dropped
##   - missing value-bearing fields default to zero/empty, never to something farmable
##   - unknown top-level fields are preserved (forward compatibility)
##   - every collection and number has a hard cap
## Resource state (v2): resources[node_id] = {"remaining": int, "regrow_at": unix seconds}.
## A node with no entry is untouched (full). Only depleted/partly harvested nodes are stored.
## Structure record: {"type", "x", "y", "z", "r", "h"} - snapped centre x/z, base y,
## rotation 0/1, built height h (metres). Extra keys are kept.
## Not carried over (single-player, local): userId/ownership, currency, equipment,
## world.pending (the cross-server build ledger). They come back with G3 if needed.
##
## JSON note: Godot's JSON parser returns every number as float, so integer checks
## accept whole finite floats and normalize() converts them back to int.

const CURRENT_VERSION := 2

const MAX_INVENTORY_STACKS := ItemConfig.MAX_SLOTS # the pack size; extra stacks are quarantined, not dropped
const MAX_STACK_QUANTITY := 1_000_000
const MAX_ITEM_ID_LENGTH := 64
const MAX_STRUCTURES := 5000
const MAX_STRUCTURE_TYPE_LENGTH := 64
const MAX_COORD := 100_000.0
const MAX_STRUCTURE_HEIGHT := 10.0
const MAX_QUARANTINE_ENTRIES := 100
const MAX_REPAIR_LOG_ENTRIES := 20

const MAX_RESOURCE_NODES := 500
const MAX_HARVESTS_PER_NODE := 100
## regrow_at upper bound: 2100-01-01 UTC. Anything later is treated as corrupt.
const MAX_REGROW_AT := 4_102_444_800


## migrations()[n] upgrades a save from version n to n + 1. Pure, idempotent, never
## edited after shipping, never deletes value-bearing data.
static func migrations() -> Dictionary:
	return {
		# v1 -> v2 (G2): resource node state. Adds an empty map; an existing
		# "resources" value is kept as-is and checked by normalize().
		1: func(d: Dictionary) -> Dictionary:
			if not d.has("resources"):
				d["resources"] = {}
			return d,
	}


static func create_template() -> Dictionary:
	return {
		"schema_version": CURRENT_VERSION,
		"inventory": [],
		"structures": [],
		"resources": {},
		"created_at": 0,
		"updated_at": 0,
		"quarantine": [],
		"repair_log": [],
	}


# ---------------------------------------------------------------- helpers

static func _is_number(v: Variant) -> bool:
	return (typeof(v) == TYPE_INT) or (typeof(v) == TYPE_FLOAT and is_finite(v))


static func _is_integer(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	return typeof(v) == TYPE_FLOAT and is_finite(v) and v == floorf(v) and absf(v) < 9.0e15


static func _valid_id(id: Variant, max_len: int) -> bool:
	if typeof(id) != TYPE_STRING or id.is_empty() or id.length() > max_len:
		return false
	for c in id:
		if not (c == "_" or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9")):
			return false
	return true


static func stack_problem(stack: Variant) -> String:
	if typeof(stack) != TYPE_DICTIONARY:
		return "stack is not a dictionary"
	if not _valid_id(stack.get("item_id"), MAX_ITEM_ID_LENGTH):
		return "invalid item_id"
	var q: Variant = stack.get("quantity")
	if not _is_integer(q) or q < 1 or q > MAX_STACK_QUANTITY:
		return "invalid quantity"
	return ""


static func resource_problem(id: Variant, e: Variant) -> String:
	if not _valid_id(id, MAX_ITEM_ID_LENGTH):
		return "invalid node id"
	if typeof(e) != TYPE_DICTIONARY:
		return "entry is not a dictionary"
	var r: Variant = e.get("remaining")
	if not _is_integer(r) or r < 0 or r > MAX_HARVESTS_PER_NODE:
		return "invalid remaining"
	var t: Variant = e.get("regrow_at")
	if not _is_integer(t) or t < 0 or t > MAX_REGROW_AT:
		return "invalid regrow_at"
	return ""


static func structure_problem(s: Variant) -> String:
	if typeof(s) != TYPE_DICTIONARY:
		return "structure is not a dictionary"
	if not _valid_id(s.get("type"), MAX_STRUCTURE_TYPE_LENGTH):
		return "invalid type"
	for axis in ["x", "y", "z"]:
		var v: Variant = s.get(axis)
		if not _is_number(v) or absf(v) > MAX_COORD:
			return "invalid position"
	var r: Variant = s.get("r")
	if not (_is_integer(r) and (int(r) == 0 or int(r) == 1)):
		return "invalid rotation"
	var h: Variant = s.get("h")
	if not _is_number(h) or h <= 0.0 or h > MAX_STRUCTURE_HEIGHT:
		return "invalid height"
	return ""


# ---------------------------------------------------------------- migrate

## Returns {"status": "Ok" | "FutureVersion" | "Failed", "reason": String}.
static func migrate_with(data: Variant, migrations: Dictionary, target_version: int) -> Dictionary:
	if typeof(data) != TYPE_DICTIONARY:
		return {"status": "Failed", "reason": "save data is not a dictionary"}
	if not data.has("schema_version"):
		data["schema_version"] = 1 # very old or hand-edited: assume the first version
	var v: Variant = data["schema_version"]
	if not _is_integer(v) or v < 1:
		return {"status": "Failed", "reason": "invalid schema_version %s" % str(v)}
	data["schema_version"] = int(v)
	if data["schema_version"] > target_version:
		return {"status": "FutureVersion", "reason": "stored v%d > supported v%d" % [data["schema_version"], target_version]}
	while data["schema_version"] < target_version:
		var from: int = data["schema_version"]
		if not migrations.has(from):
			return {"status": "Failed", "reason": "no migration from v%d" % from}
		var step: Callable = migrations[from]
		var result: Variant = step.call(data)
		if typeof(result) != TYPE_DICTIONARY:
			return {"status": "Failed", "reason": "migration v%d returned %s" % [from, type_string(typeof(result))]}
		if not is_same(result, data): # migrations work in place so the caller's dict stays the save
			data.clear()
			data.merge(result)
		data["schema_version"] = from + 1
	return {"status": "Ok", "reason": ""}


static func migrate(data: Variant) -> Dictionary:
	return migrate_with(data, migrations(), CURRENT_VERSION)


# ---------------------------------------------------------------- normalize

## Run once after load + migrate. Returns {"ok", "hard_error", "notes"}.
## hard_error: "Invalid" (not a dictionary) or "QuarantineFull". On a hard error
## the caller must not start the game on this data and must not overwrite the file.
static func normalize(data: Variant, now: int) -> Dictionary:
	var notes: Array[String] = []
	var result := {"ok": true, "hard_error": "", "notes": notes}
	if typeof(data) != TYPE_DICTIONARY:
		result["ok"] = false
		result["hard_error"] = "Invalid"
		notes.append("save data is not a dictionary")
		return result

	if typeof(data.get("quarantine")) != TYPE_ARRAY:
		var old: Variant = data.get("quarantine")
		data["quarantine"] = []
		if old != null:
			data["quarantine"].append({"field": "quarantine", "value": old, "reason": "not an array", "at": now})
			notes.append("quarantine was not an array; preserved inside new quarantine")
	if typeof(data.get("repair_log")) != TYPE_ARRAY:
		data["repair_log"] = []

	var quarantine := func(field: String, value: Variant, reason: String) -> void:
		data["quarantine"].append({"field": field, "value": value, "reason": reason, "at": now})
		notes.append("quarantined %s: %s" % [field, reason])

	for field in ["inventory", "structures"]:
		if not data.has(field):
			data[field] = []
			notes.append("filled missing %s" % field)

	# inventory
	if typeof(data["inventory"]) != TYPE_ARRAY:
		quarantine.call("inventory", data["inventory"], "not an array")
		data["inventory"] = []
	else:
		var kept: Array = []
		for i in data["inventory"].size():
			var stack: Variant = data["inventory"][i]
			var p := stack_problem(stack)
			if p == "" and ItemConfig.has_item(stack["item_id"]) and int(stack["quantity"]) > ItemConfig.max_stack(stack["item_id"]):
				p = "over max_stack"
			if p != "":
				quarantine.call("inventory[%d]" % i, stack, p)
			elif kept.size() >= MAX_INVENTORY_STACKS:
				quarantine.call("inventory[%d]" % i, stack, "over stack limit")
			else:
				kept.append({"item_id": stack["item_id"], "quantity": int(stack["quantity"])})
		data["inventory"] = kept

	# structures
	if typeof(data["structures"]) != TYPE_ARRAY:
		quarantine.call("structures", data["structures"], "not an array")
		data["structures"] = []
	else:
		var kept_s: Array = []
		for i in data["structures"].size():
			var s: Variant = data["structures"][i]
			var p := structure_problem(s)
			if p != "":
				quarantine.call("structures[%d]" % i, s, p)
			elif kept_s.size() >= MAX_STRUCTURES:
				quarantine.call("structures[%d]" % i, s, "over structure limit")
			else:
				var copy: Dictionary = s.duplicate(true)
				copy["r"] = int(s["r"])
				kept_s.append(copy)
		data["structures"] = kept_s

	# resources (v2)
	if not data.has("resources"):
		data["resources"] = {}
		notes.append("filled missing resources")
	if typeof(data["resources"]) != TYPE_DICTIONARY:
		quarantine.call("resources", data["resources"], "not a dictionary")
		data["resources"] = {}
	else:
		var kept_r := {}
		for id in data["resources"]:
			var e: Variant = data["resources"][id]
			var p := resource_problem(id, e)
			if p != "":
				quarantine.call("resources.%s" % str(id), e, p)
			elif kept_r.size() >= MAX_RESOURCE_NODES:
				quarantine.call("resources.%s" % str(id), e, "over node limit")
			else:
				kept_r[id] = {"remaining": int(e["remaining"]), "regrow_at": int(e["regrow_at"])}
		data["resources"] = kept_r

	for field in ["created_at", "updated_at"]:
		var t: Variant = data.get(field)
		if t == null:
			data[field] = 0
		elif not _is_integer(t) or t < 0:
			quarantine.call(field, t, "invalid timestamp")
			data[field] = 0
		else:
			data[field] = int(t)
	if data["created_at"] == 0:
		data["created_at"] = now

	if data["quarantine"].size() > MAX_QUARANTINE_ENTRIES:
		result["ok"] = false
		result["hard_error"] = "QuarantineFull"
		notes.append("quarantine has %d entries (cap %d)" % [data["quarantine"].size(), MAX_QUARANTINE_ENTRIES])
		return result

	if notes.size() > 0:
		data["repair_log"].append({"at": now, "notes": notes.duplicate()})
		while data["repair_log"].size() > MAX_REPAIR_LOG_ENTRIES:
			data["repair_log"].pop_front()
	return result


# ---------------------------------------------------------------- invariants

## Strict check after every gameplay change. Returns "" when valid, else the first problem.
static func check_invariants(data: Variant) -> String:
	if typeof(data) != TYPE_DICTIONARY:
		return "save is not a dictionary"
	if data.get("schema_version") != CURRENT_VERSION:
		return "schema_version is not %d" % CURRENT_VERSION
	for field in ["inventory", "structures", "quarantine", "repair_log"]:
		if typeof(data.get(field)) != TYPE_ARRAY:
			return "%s is not an array" % field
	if data["inventory"].size() > MAX_INVENTORY_STACKS:
		return "too many inventory stacks"
	for i in data["inventory"].size():
		var p := stack_problem(data["inventory"][i])
		if p != "":
			return "inventory[%d]: %s" % [i, p]
	for stack in data["inventory"]:
		if ItemConfig.has_item(stack["item_id"]) and int(stack["quantity"]) > ItemConfig.max_stack(stack["item_id"]):
			return "stack of %s over max_stack" % stack["item_id"]
	if data["structures"].size() > MAX_STRUCTURES:
		return "too many structures"
	for i in data["structures"].size():
		var p := structure_problem(data["structures"][i])
		if p != "":
			return "structures[%d]: %s" % [i, p]
	if typeof(data.get("resources")) != TYPE_DICTIONARY:
		return "resources is not a dictionary"
	if data["resources"].size() > MAX_RESOURCE_NODES:
		return "too many resource entries"
	for id in data["resources"]:
		var p := resource_problem(id, data["resources"][id])
		if p != "":
			return "resources.%s: %s" % [str(id), p]
	if data["quarantine"].size() > MAX_QUARANTINE_ENTRIES:
		return "quarantine over cap"
	return ""


# ---------------------------------------------------------------- encoding

static func to_json(data: Dictionary) -> String:
	return JSON.stringify(data, "\t", true)


## Returns {"ok", "data", "reason"}. Does not normalize; the caller runs migrate + normalize.
static func from_json(text: String) -> Dictionary:
	var json := JSON.new()
	var err := json.parse(text)
	if err != OK:
		return {"ok": false, "data": null, "reason": "parse error line %d: %s" % [json.get_error_line(), json.get_error_message()]}
	if typeof(json.data) != TYPE_DICTIONARY:
		return {"ok": false, "data": null, "reason": "top level is not an object"}
	return {"ok": true, "data": json.data, "reason": ""}
