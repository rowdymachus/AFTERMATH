# Slice check IDs (tests/slice_cli.gd)

IDs are assigned in run order. SL01-SL52 unchanged since fc974d2 (SL30 and SL52 now check world.json, since saves are split - 9a G3.0); SL53-SL55 audit fixes; SL56-SL60 movement sanity; SL61-SL73 build preview; SL74-SL79 G3.0 save split (migration, single-writer lock). Tests move the player only through WorldAdapter.teleport_player. Regrowth uses an injected wall clock. Ghost colour and hint text are checked as node/label state, not pixels.

```
PASS SL01 fresh start loads a new save
PASS SL02 player stands on the ground
PASS SL03 take axe from the rack
PASS SL04 axe in pack
PASS SL05 second axe refused
PASS SL06 harvest from 14 m refused
PASS SL07 4 chops -> 8 wood (got 4 chops, 8 wood)
PASS SL08 tree depleted after 4 (aimed at the stump)
PASS SL09 craft 0
PASS SL10 craft 1
PASS SL11 planks 4, wood 2 (got 4, 2)
PASS SL12 third craft: not enough wood
PASS SL13 place wall ()
PASS SL14 one wall body in the world
PASS SL15 4 planks spent
PASS SL16 duplicate place refused
PASS SL17 next to the tree refused
PASS SL18 far place refused
PASS SL19 past the map edge: NoGround (got NoGround)
PASS SL20 40 degree ramp: TooSteep (got TooSteep)
PASS SL21 malformed place refused
PASS SL22 malformed intent refused
PASS SL23 refusals left the save byte-identical
PASS SL24 player could not jump over the wall (z -11.50 vs wall -12.00)
PASS SL25 jump apex ~1.03 m (got 1.07)
PASS SL26 dismantle ()
PASS SL27 wall gone, 2 planks back
PASS SL28 replayed dismantle: no second refund
PASS SL29 still 2 planks
PASS SL30 save files written on quit (world + player)
PASS SL31 reload succeeds
PASS SL32 inventory identical after reload
PASS SL33 no walls after reload (dismantled one stays gone)
PASS SL34 tree still depleted after reload
PASS SL35 tree loads as a stump
PASS SL36 reloaded stump cannot be chopped
PASS SL37 no wood from the stump
PASS SL38 keep clear of the tree (got TooCloseToFixture)
PASS SL39 keep clear of the sawhorse (got TooCloseToFixture)
PASS SL40 keep clear of the rack (got TooCloseToFixture)
PASS SL41 place on reloaded save ()
PASS SL42 perpendicular wall at the corner allowed ()
PASS SL43 two wall bodies
PASS SL44 wall through the player refused (got PlayerInTheWay)
PASS SL45 prop in the way: Blocked by the physics query (got Blocked)
PASS SL46 walls rebuilt from the save on first load
PASS SL47 planks 12 - 8 = 4 after reload
PASS SL48 rebuilt wall is on the wall layer
PASS SL49 physics ray hits the rebuilt wall
PASS SL50 reloaded wall still occupies its edge
PASS SL51 unusable saves: game does not start
PASS SL52 broken save not overwritten on exit
PASS SL53 wall over the spawn point refused (got TooCloseToFixture)
PASS SL54 depleted tree loads as a stump
PASS SL55 stump shows as a full tree after regrowth without a chop
PASS SL56 walking and jumping: no Suspect/Violation ({ "Ok": 34 })
PASS SL57 15 m jump in one sample: Violation ({ "Violation": 1, "Ok": 2 })
PASS SL58 player moved back (now (-4.2, 0.0, 0.0))
PASS SL59 action right after it refused (got RecentViolation)
PASS SL60 after the lock the action works again
PASS SL61 hint when aiming at the tree (got 'E: Chop tree (4 left)')
PASS SL62 HUD shows the hint
PASS SL63 ghost shown, placement OK ()
PASS SL64 ghost sits on the snapped edge ((1.0, 1.2, -12.0) vs (1.0, -12.0))
PASS SL65 ghost is green
PASS SL66 build hint says OK (got 'Build: click to place · R rotate · B exit — OK')
PASS SL67 preview changed nothing
PASS SL68 place where the ghost was green ()
PASS SL69 ghost on the new wall: Occupied (Occupied)
PASS SL70 ghost is red
PASS SL71 hint explains why (got 'Build: click to place · R rotate · B exit — a wall is already there')
PASS SL72 rotated ghost near the rack: red, TooCloseToFixture (TooCloseToFixture)
PASS SL73 ghost hidden outside build mode
PASS SL74 G2 save.json migrated on load
PASS SL75 split files written by the migration
PASS SL76 second game on the same world refused (this world is open in another game (LockedByOther))
PASS SL77 the refused game did not remove the first game's lock
PASS SL78 lock released when the game closes
PASS SL79 the world opens again after the first game closed
```
