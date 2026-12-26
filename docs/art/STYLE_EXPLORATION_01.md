# Style exploration 01: handcrafted medieval story-realism

Status: **concept for owner review**, 2026-12-25. Not approved, not in the game. It builds on
Visual Direction v0.1 (in Notion) and replaces nothing in it. The first art set in
`assets/world/` is unchanged.

**Round 2 (same day).** The owner said "close, but adjust": a bit more realistic, less yellow and
clearer light, and more work on the oak, ground, rock, stone wall and axe. House wear stays as it
is. Round 2 pictures are in `exploration_02/` under the same names, and
`0_before_after.jpg` compares the two. 

**Round 3 (2026-12-26).** The owner said "we need basic but super quality". So: fewer things, simpler
shapes, each one finished better. Seed heads, weeds, clover, flowers, dead leaves, path pebbles, the
dead branch, the leaning prop and the criss-cross roof rods are gone. Stones are fewer, bigger and
properly rounded; the grass is short, soft and one colour with the ground; the oak has small leaves
in one full crown; the roof ends roll over; the light is clearer. The broken clay panel and the
patch of new straw stay. Round 3 pictures are in `exploration_03/` under the same names, and
`0_before_after.jpg` compares rounds 2 and 3. **The colours and numbers below are round 3.**

Round 1 pictures stay in `exploration_01/`. All were rendered live in Godot 4.8, with no paint-over.

| Picture | Shows |
|---|---|
| `1_together.jpg` | all six pieces in one place |
| `2_house.jpg`, `8_clay.jpg` | the timber-and-wattle house, and its broken clay panel |
| `3_oak.jpg` | the oak |
| `4_axe.jpg` | the crude axe |
| `5_rock.jpg`, `6_stone_wall.jpg` | limestone rock, dry-stone wall |
| `7_ground.jpg` | grass, earth and path |
| `9_grey_test.jpg` | the first picture in grey, to check that shapes read without colour |

## The style in one line

**A real medieval place, as if carved and painted by hand.** Real proportions and real building
methods; simplified shapes and brush-painted surfaces.

What makes it ours:

1. **Carved, not blocky and not smooth.** Beams bow and taper, edges are cut soft, no two stones
   match. Nothing is a perfect box.
2. **Painted, not photographed.** Surfaces show calm, broad brush strokes with a little fine detail. Lights lean warm and darks
   lean cool. Worn edges are painted lighter.
3. **Every object has a past.** The house has a sagging roof with a patch of newer straw, one
   panel of fresher clay, one where the clay fell off and shows the woven rods. The wall's end has collapsed. An older house's footing lies in the grass.
4. **Things are built the way they were built.** Stone footing, sill beam, posts, braces, woven
   rods, clay, straw pinned with hazel. That is also what lets players build in the same language.

## Palette

| Use | Colour | Use | Colour |
|---|---|---|---|
| Old timber | `#55493C` | Shaded grass | `#506234` |
| Weathered clay | `#BDB39E` | Sunlit grass | `#718149` |
| Newer clay | `#BAA483` | Moss | `#5E6630` |
| Old straw | `#7A6F58` | Earth, paths | `#705E4A` |
| Newer straw | `#998763` | Limestone | `#888781` |
| Bark | `#696053` | Rough iron | `#54524F` |

Nothing here is pure black or strongly saturated. Madder red, woad blue and weld yellow stay
reserved for cloth, banners and ownership, as v0.1 says.

## Materials

| Material | Treatment |
|---|---|
| Timber | long strokes along the grain, pale worn edges |
| Clay | broad soft dabs, darker in the corners |
| Straw | fine layered strokes, moss creeping in, heavier on the north side |
| Stone | the same broad dabs, cool in shade, moss on top |
| Bark | wide strokes, dark cracks painted last |
| Iron | dull and dark; only the cutting edge is bright. No shine anywhere |

## Proposal for Godot 4.8

- **One shared material for everything solid.** One small painted picture (512 x 512) holds wood,
  stone/clay, straw and bark, one in each colour channel. Colour comes from the model itself.
  The whole house is therefore a single draw call. Moss is added by the same shader.
- **No normal maps, reflections or real-time GI.** Corner shading is painted in. One screen effect
  (SSAO, soft shade where things touch) is on in round 3. It costs about 0.85 ms on the owner's
  card and can be switched off on weak PCs.
- **One sun with shadows to about 40 m, plus light haze.**
- **Grass is instanced,** blades shrink away with distance so no edge shows. For the game it
  should be cut into patches; in the study it is one big field.
- **Building kit later:** cut the house into 2 m wall, corner, door, window, roof and footing
  pieces that match the game's grid. Damaged and repaired versions swap in, so history can show.

| Piece | Triangles now | Production target |
|---|---|---|
| Oak | 5,673 | about 2,500 near, 250 far |
| Rock and 2 broken pieces | 3,527 | 300 to 500 |
| House | 16,304 | 6,000 to 8,000 near, 1,500 middle, 300 far |
| Stone wall, 4 m + rubble | 5,964 | 1,200 near, 200 far |
| Crude axe | 1,256 | about 1,000 in the hand, 200 on the ground |
| All grass | 54,400 | 60,000 at most, less on weak PCs |

The full scene is about 119,000 triangles (round 2: 216,000) plus up to 63,000 for shadows, in 15
draw calls. On the
owner's Radeon RX 5700 XT at 1600 x 900 it took about 3 ms of graphics time per picture, or 2.2 ms
without SSAO.
That is a strong card: **weak PCs have not been measured**, and rock, house and stone wall
are heavier than their targets. The targets are estimates to measure, not promises.

## Known weak spots

- The grass is thin when you look straight down at it.
- The far trees all share one shape, so they look alike.
- The edge of the hole in the broken clay panel is a bit jagged up close.
- Only daylight was tried: no evening, night, rain or characters yet.

## If the owner approves

Next would be v0.1's section 11, the small Heartland slice, measured on a weak PC before anything
else is made. The first art set would then be redone in this style piece by piece, keeping the
same scene names, origins and sizes so the game code does not change.

The `source/` folder in each `exploration_0x/` keeps the scripts and shaders that made the study. To rebuild it, put
them in a **copy** of the project: the two `build`/`base` scripts in `study/source/`, the shaders
in `study/shaders/`, and `study_preview.gd` in the main folder.
