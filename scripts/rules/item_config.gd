class_name ItemConfig
extends RefCounted
## Every item the game knows (port of the Roblox ItemConfig, M3).
## Ids are saved in player data: never rename one once shipped.
## Pure data, no engine dependencies.

## Gameplay inventory capacity in stacks (the save schema has a higher hard cap).
const MAX_SLOTS: int = 20

const ITEMS: Dictionary = {
	"wood": {"display_name": "Wood", "max_stack": 50},
	"plank": {"display_name": "Plank", "max_stack": 50},
	"axe_basic": {"display_name": "Crude Axe", "max_stack": 1, "tool": {"kind": "axe", "tier": 1}},
}


static func has_item(item_id: Variant) -> bool:
	return typeof(item_id) == TYPE_STRING and ITEMS.has(item_id)


static func max_stack(item_id: String) -> int:
	return int(ITEMS[item_id]["max_stack"])
