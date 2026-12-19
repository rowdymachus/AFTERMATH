# Roblox -> Godot port status

Roblox model tests at freeze: 168 (all passing in Studio, DEV v44).

| Roblox suite | Cases | Ported | Adapted | Replaced | Deferred | Godot file |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| InventoryRulesTests | 12 | 11 | 1 (I11 split; schema half is S04) | 0 | 0 | test_inventory_rules.gd |
| CraftingRulesTests | 9 | 9 | 0 | 0 | 0 | test_crafting_rules.gd |
| ProfileSchemaTests | 21 | 0 | 12 (T01-05, T09-14, T20) | 0 | 9 (T06 currency, T07 stats, T08 owner, T15 position, T16 snapshot, T17-19/T21 ledger) | test_save_schema.gd |
| StructureRulesTests | 27 | 0 | 13 (S1-S6, E0-E6 in metres; integer edge keys) | 0 | 14 (W1-W8, L1-L6: world-state leases, spec only until G3) | test_structure_rules.gd |
| MovementRulesTests | 15 | 0 | 15 (M1-M15 in metres with the Godot character values) | 0 | 0 | test_movement_rules.gd |
| PathRulesTests | 16 | 0 | 0 | 0 | 16 (same) | - |
| AirRulesTests | 25 | 0 | 0 | 0 | 25 (same) | - |
| BuildLedgerTests | 31 | 0 | 0 | 0 | 31 (spec only until G3) | - |
| RegionLaneTests | 8 | 0 | 0 | 0 | 8 (spec only until G3) | - |
| WorldStateServiceTests | 4 | 0 | 0 | 0 | 4 (spec only until G3) | - |
| **Total** | **168** | **20** | **41** | **0** | **107** | |

New Godot-only tests: JSON float round trip (1), SaveSchema structures/garbage/JSON (S02, S06, S13),
GameSession (16, incl. place/dismantle/enclosure/reload), LocalSaveBackend on the real filesystem (9).

Current run: 157 unit tests passed, 0 failed, 11 files; G2 slice scene test 79 passed, 0 failed (IDs in SLICE_CHECKS.md) - headless Godot 4.8 in the cloud workspace.
Planted-bug checks (throwaway copies, not committed): inventory all-or-nothing removed,
crafting tool rule off, schema quarantine skipped, coordinate cap removed, session range
check removed, crash inside a test, enclosure check removed from the session, enclosure window off by one, overlap end inset removed - each was caught. One planted bug (partial commit in
GameSession._commit) was not observable, because every change function is itself
all-or-nothing; G08 still checks that a refusal leaves the save byte-identical.

## Per-case ledger

| Roblox id | Status | Godot test / reason |
| --- | --- | --- |
| I01-I10, I12 | ported | test_inventory_rules.gd test_i01..test_i12 (same numbers) |
| I11 | adapted | slot/stack caps in test_i11; schema half in test_save_schema.gd test_s04 |
| U0-U8 | ported | test_crafting_rules.gd test_u0..test_u8 |
| T01 | adapted | s01 (no owner field in single-player) |
| T02 | adapted | s01, s02 (JSON round trip; floats back to int) |
| T03 | adapted | s08 |
| T04 | adapted | s03 |
| T05 | adapted | s05 |
| T06 | deferred | no currency in the slice |
| T07 | deferred | no stats in the slice |
| T08 | deferred | no owner id in a local save; returns with G3 accounts |
| T09 | adapted | s10 (FutureVersion), backend b07 |
| T10 | adapted | s11 |
| T11 | adapted | s12 |
| T12 | adapted | s09 |
| T13 | adapted | s07 |
| T14 | adapted | s14 |
| T15 | deferred | no saved position in the slice |
| T16 | deferred | no client snapshot (single process) |
| T17-T19, T21 | deferred | world.pending ledger is a G3 spec |
| T20 | adapted | s05 (structures of the wrong shape) |
| S1-S6 | adapted | test_structure_rules.gd test_s1..test_s6 (metres) |
| E0-E6 | adapted | test_structure_rules.gd test_e0..test_e6 (metres) |
| W1-W8 | deferred | WorldStateRules leases/ops: G3 spec |
| L1-L6 | deferred | LeaseClient: G3 spec |
| M1-M15 (Movement) | adapted | test_movement_rules.gd test_m01..test_m15 (metres; walk 4.5 m/s, g 9.8, jump ~1.03 m) |
| Path (16), Air (25) | deferred | noclip / hover detection: G3 spec (not in the G2 plan scope) |
| BuildLedger (31), RegionLane (8), WorldStateService (4) | deferred | G3 spec |
