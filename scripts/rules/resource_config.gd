class_name ResourceConfig
extends RefCounted
## Gathering rules (port of the Roblox ResourceConfig, M2). Distances in metres;
## the Roblox stud values are converted roughly (1 stud ~ 0.28 m) and get re-tuned
## once the scenes exist.

const NODE_TYPES: Dictionary = {
	"oak_tree": {
		"display_name": "Oak Tree",
		"action_text": "Chop",
		"yield_item_id": "wood",
		"yield_per_harvest": 2,
		"harvests_per_node": 4,
		"required_tool_kind": "axe",
		"min_tool_tier": 1,
		"interact_range": 3.0,
		"respawn_seconds": 180.0,
	},
}

## Minimum time between two successful harvests (any node).
const HARVEST_COOLDOWN_SECONDS := 0.9
## Extra metres allowed on distance checks (character width, physics jitter).
const RANGE_TOLERANCE := 0.8
## Tool givers (the woodcutter's rack): one starter axe if you own none.
const GIVER_INTERACT_RANGE := 3.0
const STARTER_TOOL := "axe_basic"
