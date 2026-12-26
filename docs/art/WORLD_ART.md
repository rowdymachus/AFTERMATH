# World art, set 1

Status: first draft, 2026-12-25. **The owner has not approved this look yet.** The game does not
load it yet either; this page tells the builder how to connect it.

All files are in `assets/world/`. They are **looks only**: no collision, no game code, no
metadata. Keep the collision boxes, positions and `set_meta` calls exactly as they are in
`greybox.gd` and `world_adapter.gd`, and swap only the visible box for a scene.

## How to load each scene

Every scene stands on its own origin: middle of the footprint, at ground height (y = 0).

| Scene (`res://assets/world/...`) | Replaces | Add it to | Position in the parent |
|---|---|---|---|
| `daylight.tscn` | `Greybox.environment()` | the scene | 0, 0, 0 |
| `ground.tscn` | the plane in `Greybox.ground()` | the `Ground` body | 0, 0, 0 |
| `heartland_dressing.tscn` | nothing (new) | the scene | 0, 0, 0 |
| `oak_tree.tscn` | the `oak_1` box | the `oak_1` body | 0, 0, 0 |
| `oak_stump.tscn` | nothing (new) | the `oak_1` body | 0, 0, 0 |
| `saw_bench.tscn` | the `saw_1` box | the `saw_1` body | 0, 0, 0 |
| `axe_rack.tscn` | the `rack_1` box | the `rack_1` body | 0, 0, 0 |
| `plank_wall.tscn` | the box in `_make_wall()` | the wall body | 0, **-h / 2**, 0 |
| `axe.tscn` | nothing (new) | the player's hand or camera | see below |

Fixtures, in `Greybox.fixture()` instead of the `MeshInstance3D` part:

```gdscript
const LOOKS := {
	"oak_1": preload("res://assets/world/oak_tree.tscn"),
	"saw_1": preload("res://assets/world/saw_bench.tscn"),
	"rack_1": preload("res://assets/world/axe_rack.tscn"),
}
body.add_child(LOOKS[f[0]].instantiate())
```

Walls, in `WorldAdapter._make_wall()` instead of the `MeshInstance3D` part. The wall body sits
at half its height, and on sloping ground it is taller than 2.4 m, so:

```gdscript
var look := preload("res://assets/world/plank_wall.tscn").instantiate()
look.position.y = -h / 2.0
look.scale.y = h / 2.4
body.add_child(look)
```

The headless server does not need any of these scenes.

Notes:

- **Chopped tree:** when the oak has 0 wood left, hide `oak_tree` and show `oak_stump`.
  The collision box stays 4 m tall unless the game rules change.
- **Axe:** the origin is where the hand holds it. The handle goes up (+Y), the cutting edge
  points forward (-Z). The rack always shows three axes (`Axe1` to `Axe3`), which can be hidden.
- **`heartland_dressing.tscn`** holds the grass, rocks, bushes, hills and far trees, already
  placed. Rocks and bushes stand 13 m or more from the middle of the map, and players walk
  **through** them. Making them solid is a rules change, because the server has to know too.
- **The hills start at the edge of the 80 x 80 m ground** and are only a picture: there is no
  floor there. Without a border, a player can walk into or off them.
- **The sun moved.** It now lights the scene from behind the start point. The old one shone
  towards the player and left everything dark on the near side.
- The saw's wooden frame stands about 0.2 m above the bench's 0.9 m collision box, and the
  oak's leaves reach outside its box. Aiming still uses the box.
- The bare earth around the oak, bench, rack and start point is set by the `worn` numbers in
  `materials/ground.tres` and `materials/grass.tres` (x, z, radius). If `HeartlandLayout`
  changes, change both.

Also there: `rock_large`, `rock_medium`, `rock_small`, `bush_round`, `bush_low`, `grass_patch`
(10 x 10 m) and `hills_backdrop`, for placing by hand.

## Triangle counts

| Thing | Triangles |
|---|---|
| Oak tree | 1,276 |
| Oak stump | 60 |
| Saw bench | 544 |
| Axe | 138 |
| Axe rack with its 3 axes | 778 |
| Plank wall | 404 (200 walls: 80,800) |
| Rocks: large / medium / small | 222 / 57 / 57 |
| Bushes: round / low | 372 / 208 |
| Ground | 2 |
| Grass, one 10 x 10 m patch | 2,520 (hidden beyond about 26 m) |
| Hills | 1,120 |
| 64 far trees together | 16,000 |

A full view is about 40,000 to 50,000 triangles plus up to 11,000 for shadows, in 17 to 29 draw
calls (Forward+). All files together are about 1.3 MB.

Measured only on the owner's PC (Radeon RX 5700 XT, 1600 x 900): about 1.5 to 4 ms of graphics
time per picture. **Not tested on a weak PC.** If one struggles, first lower
`visibility_range_end` in `grass_patch.tscn`, then turn off the sun's shadow.

It also runs in Godot's simpler "Compatibility" renderer. Colours come out clearly brighter
there, so the sun's `light_energy` needs lowering if the game ever switches to it.

## Changing the art

Everything except the shaders is made by `assets/world/source/build_world_art.gd`. The game
never runs that script. Change a number and run it **in a copy of the project**, then copy
`assets/world/` back. Hand edits to the scenes are lost at the next rebuild.

No downloads and no paid tools were used, so there are no licences to track.
