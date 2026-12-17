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
| `docs/` | Notes carried over from the Roblox design. |

## Running the tests

- **Editor:** open `tests/TestRunner.tscn` and press **F6**. Results appear in the Output panel.
- **Headless:** `godot --headless --path . -s res://tests/cli.gd` (exit code 0 = all passed).

## Rules carried over

- Server-authoritative: the client never decides outcomes.
- Saves are versioned, migrated, validated; invalid data is quarantined, never deleted.
- Rules stay pure and tested; every report says which evidence category a result is
  (pure test, in-engine test, real backend test, unverified).
