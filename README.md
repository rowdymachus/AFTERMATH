# AFTERMATH (Godot 4.8)

A persistent medieval civilization sandbox. Moved from Roblox to Godot on
2026-12-17. The Roblox version (DEV place v44) is frozen; its design documents
and test suites are the specification for this port.

## Layout

| Folder | What lives there |
| --- | --- |
| `scripts/rules/` | Pure game rules: no nodes, no scenes, no engine I/O. Everything here has unit tests. |
| `scripts/server/` | Authoritative game logic (runs in-process now, on a headless server later). |
| `scripts/client/` | Input, camera, UI, previews. Sends intents only. |
| `scenes/` | Scenes. |
| `tests/unit/` | `test_*.gd` files; every `test_*` method is a case. |
| `docs/` | `PLAN.md` (milestones G0-G3), `PORT_STATUS.md` (what came over from Roblox). |

## Authority boundary

Client code (input, UI, scenes) never changes game state. It calls
`GameSession.handle_intent({...})` with ids only; `GameSession` checks the rules and
is the only writer of the save. Positions come from the trusted world side, never
from an intent. In single-player this keeps the architecture ready for a separate
server (G3); it is not anti-cheat.

## Running the tests

- **Editor:** open `tests/TestRunner.tscn` and press **F6**. Results appear in the Output panel.
- Every test method ends with `return true`; a script error midway is reported as "did not finish".
- Save tests write only under `user://test_saves/` and remove their own folders.
- **Headless:** `godot --headless --path . -s res://tests/cli.gd` (exit code 0 = all passed).
- **Slice (real scene + physics):** `godot --headless --path . -s res://tests/slice_cli.gd`.
- **Screen, effects and sounds (real assets, headless):** `godot --headless --path . -s res://tests/feel_cli.gd`.
- **Server boundary (real processes):** `tests/server_boundary.sh <path to godot>`.
- **Lock race (real processes):** `tests/lock_race.sh <path to godot> 8` (Linux/macOS shell).

## Playing the slice

Press F5 (main scene is `scenes/main.tscn`) or open it and press F6. Controls: WASD, mouse, Space, E use, B build mode (ghost wall), left click place, R rotate, X dismantle, F5 save.

## Rules carried over

- Server-authoritative: the client never decides outcomes.
- Saves are versioned, migrated, validated; invalid data is quarantined, never deleted.
- Rules stay pure and tested; every report says which evidence category a result is
  (pure test, in-engine test, real backend test, unverified).
