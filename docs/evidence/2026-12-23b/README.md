# Evidence 2026-12-23b - G3.1, first part: bots contending for the ONE player session

Tests only; no file under scripts/ changed. Linux cloud, loopback, separate OS processes.
`python3 tests/net_multi.py <godot> 20 100` -> 25 PASS, 0 FAIL, exit 0. 20 fresh worlds,
4 bots each: 563 guest visits, 53 replays,
20 kill -9, 20 graceful restarts. Half the rounds use a UDP relay (SIMULATED bad network:
670 packets lost, 384 duplicated, 5-90 ms delay with reordering).

Checked per round against disk + server log + what every client was told: wood matches the
oak exactly; at most one axe, equal to the claim; no request executed twice or answered
differently; no unit given twice; no progress lost between welcomes; no guest or forbidden
action succeeds; no epoch reissued; clean exits, no locks left.

Planted bugs, all caught: retries not recorded; change not saved before the reply; guests
may act; epochs reused.

Regression, 0 failures: cli 186, slice 79, net_handshake 28, net_harvest 39, net_axe 15,
net_move 16, server_boundary 29, owner_slot 4. Not rerun: launcher, stop and lock suites.

NOT covered, because the server has one player session and one player file per world:
per-player inventories, two PLAYERS racing for an axe or the last wood, seeing each other.
Whoever connects next after the owner leaves gets the same pack and position.
