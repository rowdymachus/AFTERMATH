class_name RecipeConfig
extends RefCounted
## Every recipe and workstation type (port of the Roblox RecipeConfig, M3).
## The client reads this only to draw the crafting panel; the session never takes
## recipe contents from a client intent: the intent names a station and a recipe id.
##
## Rules (checked at startup by CraftingRules.validate_config; a bad entry stops the game):
##   * ids: letters, digits, underscore
##   * inputs/outputs: non-empty arrays of {item_id, quantity}; items exist in
##     ItemConfig; quantities positive integers; no item listed twice
##   * a recipe's station must exist in STATIONS
##   * NO recipe may consume a tool item (the starter-axe rack hands out one axe
##     if you own none, so a consumable axe would be an infinite source)
## Recipe and station ids must never be renamed once shipped.

const RECIPES: Dictionary = {
	"planks_basic": {
		"display_name": "Planks",
		"station": "sawhorse",
		"inputs": [{"item_id": "wood", "quantity": 3}],
		"outputs": [{"item_id": "plank", "quantity": 2}],
	},
}

## interact_range is in metres (Godot units). The Roblox value was 8 studs (~2.2 m);
## it is re-derived for Godot when the station scene exists.
const STATIONS: Dictionary = {
	"sawhorse": {"display_name": "Sawhorse", "action_text": "Use", "interact_range": 2.5},
}

## Per-player time between crafts (any station). The session enforces it.
const CRAFT_COOLDOWN_SECONDS: float = 1.0


static func as_config() -> Dictionary:
	return {"recipes": RECIPES, "stations": STATIONS, "craft_cooldown_seconds": CRAFT_COOLDOWN_SECONDS}
