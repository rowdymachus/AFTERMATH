class_name StructureConfig
extends RefCounted
## Player-placed structures (port of the Roblox StructureConfig, M7 design v3.2).
## Units are metres. Roblox values were studs; converted, not copied:
##   grid 4 studs -> 2.0 m, wall 4 x 8 x 1 studs -> 2.0 x 2.4 x 0.3 m.
## Height must stay above what the player can jump; the G2 character controller is
## tuned to that (checked in the slice), not the other way round.
## Ids are saved: never rename one once shipped.

const STRUCTURES: Dictionary = {
	"plank_wall": {
		"display_name": "Plank wall",
		"width": 2.0,      # along the wall (local X)
		"height": 2.4,     # above the highest ground point under it
		"thickness": 0.3,  # local Z
		"cost": {"item_id": "plank", "quantity": 4},
		"refund": {"item_id": "plank", "quantity": 2},
	},
}

const GRID := 2.0                 ## walls lie on grid lines, end to end
const PLACE_RANGE := 5.0          ## player to footprint centre
const DISMANTLE_RANGE := 5.0
const MAX_GROUND_SPREAD := 0.5    ## lowest to highest ground point under it
const MIN_GROUND_NORMAL_Y := 0.85 ## slope <= ~32 degrees at every sample
const KEEP_CLEAR_OF_PLAYER := 0.8 ## around the footprint
const KEEP_CLEAR_OF_FIXTURES := 3.0 ## from resource nodes, stations, tool racks
const MAX_STRUCTURES := 200       ## single-player cap (SaveSchema hard cap is higher)
const COOLDOWN_SECONDS := 0.5

## Enclosure (anti-trap) window, design v3.2-2. Do not change without updating
## EnclosureRules tests E0-E6.
const ENCLOSE_RADIUS_CELLS := 8   ## 17 x 17 cells = 34 x 34 m around the player's cell
const MAP_MIN_CELL := -1024       ## placement bounds x, z in [-2048, 2048) m
const MAP_MAX_CELL := 1023
## Accepted request coordinates |x|, |z| <= COORD_LIMIT, so a snapped footprint never leaves the map.
const COORD_LIMIT := 2046.0
