class_name HeartlandLayout
extends RefCounted
## The fixed G2/G3 slice layout, shared by the standalone scene (main.gd) and the
## headless server (ServerMain), so both judge range against the same positions.
## Metres. Temporary greybox values.

const SPAWN := Vector3(0, 0, -2)
const TREE_POS := Vector3(6, 0, 0)
const SAW_POS := Vector3(0, 0, 6)
const RACK_POS := Vector3(-6, 0, 0)

## Resource nodes the server registers: id -> {type, position}
const NODES := {
	"oak_1": {"type": "oak_tree", "position": TREE_POS},
}

## Tool givers the server registers: id -> position (the starter-axe rack)
const GIVERS := {
	"rack_1": RACK_POS,
}
