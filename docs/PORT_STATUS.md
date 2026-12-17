# Roblox -> Godot port status

Roblox model tests at freeze: 168 (all passing in Studio, DEV v44).

| Roblox suite | Cases | Ported | Adapted | Replaced | Deferred | Godot file |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| InventoryRulesTests | 12 | 11 | 1 (I11 split; schema half is S04) | 0 | 0 | test_inventory_rules.gd |
| CraftingRulesTests | 9 | 9 | 0 | 0 | 0 | test_crafting_rules.gd |
| ProfileSchemaTests | 21 | 0 | 12 (T01-05, T09-14, T20) | 0 | 9 (T06 currency, T07 stats, T08 owner, T15 position, T16 snapshot, T17-19/T21 ledger) | test_save_schema.gd |
| StructureRulesTests | 27 | 0 | 0 | 0 | 27 (G1 batch 2, before the wall slice) | - |
| MovementRulesTests | 15 | 0 | 0 | 0 | 15 (re-derived for Godot physics in G2) | - |
| PathRulesTests | 16 | 0 | 0 | 0 | 16 (same) | - |
| AirRulesTests | 25 | 0 | 0 | 0 | 25 (same) | - |
| BuildLedgerTests | 31 | 0 | 0 | 0 | 31 (spec only until G3) | - |
| RegionLaneTests | 8 | 0 | 0 | 0 | 8 (spec only until G3) | - |
| WorldStateServiceTests | 4 | 0 | 0 | 0 | 4 (spec only until G3) | - |
| **Total** | **168** | **20** | **13** | **0** | **135** | |

New Godot-only tests: JSON float round trip (1), SaveSchema structures/garbage/JSON (S02, S06, S13),
GameSession (9), LocalSaveBackend on the real filesystem (9).

Current run: 54 passed, 0 failed, 5 files - headless Godot 4.8 in the cloud workspace.
Planted-bug checks (throwaway copies, not committed): inventory all-or-nothing removed,
crafting tool rule off, schema quarantine skipped, coordinate cap removed, session range
check removed, crash inside a test - each was caught. One planted bug (partial commit in
GameSession._commit) was not observable, because every change function is itself
all-or-nothing; G08 still checks that a refusal leaves the save byte-identical.
