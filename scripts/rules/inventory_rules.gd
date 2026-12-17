class_name InventoryRules
extends RefCounted
## Pure inventory rules (port of the Roblox InventoryRules, M3).
## No engine dependencies, no side effects outside the array it is given.
## An inventory is an Array of stacks: {"item_id": String, "quantity": int}.
##
## Rules:
##   * Capacity = ItemConfig.MAX_SLOTS stacks; each stack holds up to the item's max_stack.
##   * Adding is all-or-nothing: if the full quantity does not fit, nothing changes.
##   * Existing stacks of the item are filled first, then new stacks are opened.
##   * Unknown item ids are refused (only items in ItemConfig can be added).
##   * Stacks of unknown items already in the inventory still occupy a slot.
##   * Oversized legacy stacks count as full and are never redistributed.
## Every mutating function returns {"ok": bool, "reason": String}.


static func is_positive_integer(n: Variant) -> bool:
	if typeof(n) == TYPE_INT:
		return n >= 1
	if typeof(n) == TYPE_FLOAT:
		return is_finite(n) and n >= 1.0 and n == floorf(n)
	return false


static func max_slots() -> int:
	return ItemConfig.MAX_SLOTS


static func count(inventory: Array, item_id: String) -> int:
	var total := 0
	for stack in inventory:
		if stack["item_id"] == item_id:
			total += int(stack["quantity"])
	return total


## How many more of item_id fit right now.
static func space_for(inventory: Array, item_id: String) -> int:
	if not ItemConfig.has_item(item_id):
		return 0
	var cap := ItemConfig.max_stack(item_id)
	var space := 0
	for stack in inventory:
		if stack["item_id"] == item_id:
			space += maxi(0, cap - int(stack["quantity"]))
	var free_slots := maxi(0, ItemConfig.MAX_SLOTS - inventory.size())
	return space + free_slots * cap


static func can_add(inventory: Array, item_id: Variant, quantity: Variant) -> Dictionary:
	if not ItemConfig.has_item(item_id):
		return {"ok": false, "reason": "UnknownItem"}
	if not is_positive_integer(quantity):
		return {"ok": false, "reason": "BadQuantity"}
	if space_for(inventory, item_id) < int(quantity):
		return {"ok": false, "reason": "NoSpace"}
	return {"ok": true, "reason": ""}


## Adds in place. All-or-nothing.
static func add(inventory: Array, item_id: Variant, quantity: Variant) -> Dictionary:
	var check := can_add(inventory, item_id, quantity)
	if not check["ok"]:
		return check
	var cap := ItemConfig.max_stack(item_id)
	var remaining := int(quantity)
	for stack in inventory:
		if remaining == 0:
			break
		if stack["item_id"] == item_id and int(stack["quantity"]) < cap:
			var take := mini(cap - int(stack["quantity"]), remaining)
			stack["quantity"] = int(stack["quantity"]) + take
			remaining -= take
	while remaining > 0:
		var take := mini(cap, remaining)
		inventory.append({"item_id": item_id, "quantity": take})
		remaining -= take
	return {"ok": true, "reason": ""}


## Removes in place, taking from the LAST stacks first. All-or-nothing.
## Empty stacks are removed so the array stays contiguous.
static func remove(inventory: Array, item_id: String, quantity: Variant) -> Dictionary:
	if not is_positive_integer(quantity):
		return {"ok": false, "reason": "BadQuantity"}
	if count(inventory, item_id) < int(quantity):
		return {"ok": false, "reason": "NotEnough"}
	var remaining := int(quantity)
	for i in range(inventory.size() - 1, -1, -1):
		if remaining == 0:
			break
		var stack: Dictionary = inventory[i]
		if stack["item_id"] == item_id:
			var take := mini(int(stack["quantity"]), remaining)
			stack["quantity"] = int(stack["quantity"]) - take
			remaining -= take
			if stack["quantity"] == 0:
				inventory.remove_at(i)
	return {"ok": true, "reason": ""}
