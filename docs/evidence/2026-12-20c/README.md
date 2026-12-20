# Evidence 2026-12-20c - starter axe claim + server-authoritative movement (cloud, Linux)

All runs: headless Godot 4.8 stable, Linux cloud workspace, loopback only. Evidence class:
**in-process** (cli, slice, startup) and **separate-process loopback** (all *.sh). No
Windows/macOS run, no owner-PC run, no native helper (not built yet).

| Suite | Result |
|---|---|
| cli (unit) | 172 passed, 0 failed (13 files) |
| slice | 79 passed, 0 failed |
| startup (--quit-after 120) | exit 0, no errors |
| net_handshake | ~~29 PASS~~ 28 checks PASS (corrected 2026-12-20d: 29 counted the suite's footer line) |
| net_harvest | ~~40 PASS~~ 39 checks PASS (corrected, same reason) |
| net_axe (new) | 15 PASS |
| net_move (new) | ~~15 PASS~~ 14 checks PASS (corrected, same reason) |
| server_boundary | 29 PASS |
| lifecycle | 13 PASS |
| stop_race | 7 PASS (still NOT race-free; see ARCHITECTURE) |
| lock_race | PASS |
| owner_slot | 4 PASS |
| nonroot_stop (as user tester) | 9 PASS |

Planted bugs (each in a /tmp copy, never committed), all caught:
- ServerMotion credit cap removed -> unit V02 FAIL, net_move speed hack moved 2.63 m FAIL.
- AlreadyClaimed check removed -> unit G07, G22 FAIL; net_axe "take again" FAIL.
- claim not written with the axe -> refused by the commit invariant; G07, G22, net_axe FAIL.
- protocol accepts a move carrying `pos` -> unit P02 FAIL.
- welcome adds a plank to the player doc -> net_handshake "player doc changed" FAIL.

Regression found and fixed in this round: the pushed ledger-v2 commit ee2fe9e failed
net_handshake check "world tree byte-identical", because every welcome now saves a
request-id epoch to the player doc (and a save leaves .bak copies). The check was replaced
by a stricter pair: world.json and every other world file byte-identical, and the player
doc identical except `applied_requests`.
