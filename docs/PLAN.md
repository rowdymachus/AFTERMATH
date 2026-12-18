# AFTERMATH on Godot: plan v1

v0 was conditionally accepted by the co-reviewer with 8 corrections; all 8 are in
this version. Engine: Godot 4.8 stable (4.8.stable.official.6b1d9928d), GDScript with
static typing. Backend: decided later; local saves first.

## Principles

1. **Authority boundary from G0.** Client code sends intents (ids only); `GameSession`
   validates and is the only writer of state. Single-player: architectural, not anti-cheat.
2. **Rules vs adapters.** `scripts/rules/` is pure (no nodes, no files, no physics).
   Adapters (scenes, physics, input, UI, file I/O, later networking) live elsewhere.
3. **No blind 1:1 test port.** Each Roblox case is counted as ported, adapted,
   replaced or deferred (`PORT_STATUS.md`), plus new Godot-specific tests.
4. **Evidence categories** in every report: pure test in headless Godot, in-engine
   scene test, real-filesystem test, owner-verified in the editor, unverified.

## Milestones

**G0 - toolchain and skeleton** (done)
- Godot 4.8 stable pinned; Linux binary SHA-512 checked against the official SHA512-SUMS.
- Export templates: install the matching 4.8.stable templates before the first export (not needed yet).
- Project-native test runner (no plugins): headless CLI + editor F6 scene; exit code 0/1.
- A script error inside a test counts as a failure ("did not finish"); verified with a planted crash.
- Folder layout and conventions in README.md.

**G1 - rules and the trusted session** (done)
- Batch 1 (done): ItemConfig, InventoryRules, RecipeConfig, CraftingRules,
  ResourceConfig, SaveSchema v1 (migrate / normalize with quarantine / invariants / JSON),
  GameSession (harvest, craft, take_tool intents), LocalSaveBackend (safe writes).
- Batch 2 (done): StructureConfig + StructureGeometry + EnclosureRules port (metres,
  grid 2 m, integer edge keys), place/dismantle intents in GameSession. Ground height and
  obstacle checks come from injected world queries (physics side in G2).
- Deferred as specs (not ported until G3 needs them): BuildLedgerRules, region leases,
  epochs/watermarks, RegionLane, WorldStateService.

G1 acceptance:
- every ported rule has tests in headless Godot 4.8 and passes;
- planted bugs are caught (at least one per module);
- the session refuses malformed intents, out-of-range actions, cooldown spam and
  smuggled quantities/recipes, and never changes state on a refusal;
- save safety (correction 7): temp file + flush/close + read-back, previous version kept,
  validate on load, quarantine bad values, copy unusable files aside and never overwrite
  them, interruption and corruption tested on the real filesystem.

**G2 - first playable slice** (fixed scope)
gather -> craft -> place / dismantle one plank wall -> save -> quit -> reload.
No combat, territory, multiplayer or backend. Movement validation is re-derived for
Godot physics (correction 6), small scope: speed/teleport sanity only. Done:
MovementRules M4 core (M1-M15 adapted, SL56-SL60 in the scene).

**G3 - separate server** (design v0 drafted in Notion: "AFTERMATH · G3 Design v0:
Separate Server Process (draft)". Owner adopted the recommendations provisionally on
2026-12-18. G3.0 step 1 done: save split + journal + world lock (SplitSaveStore).
Step 2 done: protocol v0 module (pure validation, PeerGuard).
Step 3 done: process roles + authoritative server mode (StoreAuthority, ServerMain,
ClientMain), tests/server_boundary.sh.
Next G3.0 steps: transport-composition tests (ordered channel, byte cap, bounded logs),
then hello/welcome-only loopback over ENet; gameplay intents only after that passes.)
A genuinely separate headless Godot process plus a protocol. `GameSession` moves there;
the client sends the same intents over the wire. Backend choice is made here.

## Platform notes (save files)

- We never rename onto an existing file (old save -> .bak first, then temp -> main),
  so correctness does not depend on rename-replace being atomic on every filesystem.
- `FileAccess.flush()` is not a guaranteed fsync on every platform: a power cut right
  after a save can still lose that last save. The .bak then holds the one before it.
- Windows behaviour of the rename path is not verified yet; it needs one run on the
  owner's PC (F6 test runner).

## Open decisions

- Backend for G3 (owner: "decide later").
- Remote repository: github.com/rowdymachus/AFTERMATH (private), branch main.
  Roblox archive stays separate and read-only.
- Units: Roblox studs converted at ~0.28 m; ranges get re-tuned once scenes exist.
- Wall 2.4 m high must stay above the G2 character jump; the controller is tuned to it.
